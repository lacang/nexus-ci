"""天枢 Nexus v0.4 · Dot（个人大总管，直接复用 Hermes 人格/记忆/执行）。

不新建智能体、不复制记忆库：Dot 会话就是 Hermes 会话；记忆只读解析 Hermes 的
`/opt/data/memories/USER.md` 与 `MEMORY.md`；briefing 只聚合真实任务/提醒/异常。
"""
from __future__ import annotations

import asyncio
import json
import os
import time
from pathlib import Path
from typing import Any, Awaitable, Callable

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request

HERMES_BASE = os.environ.get("NEXUS_HERMES_BASE", "http://127.0.0.1:8642").rstrip("/")
MEMORY_DIR = Path(os.environ.get("NEXUS_MEMORY_DIR", "/opt/data/memories"))
ENV_FILE = Path("/opt/data/.env")
STATE_DEFAULT = Path(__file__).resolve().parent / ".state"


def _read_env_key(name: str) -> str:
    try:
        for line in ENV_FILE.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            if k.strip() == name:
                return v.strip().strip('"').strip("'")
    except Exception:
        pass
    return os.environ.get(name, "")


def _now_ms() -> int:
    return int(time.time() * 1000)


def _parse_memory_file(path: Path) -> list[str]:
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return []
    facts: list[str] = []
    for part in text.split("§"):
        s = " ".join(part.strip().split())
        if s:
            facts.append(s)
    return facts


def read_memory() -> dict[str, Any]:
    files = []
    latest = 0.0
    for name in ("USER.md", "MEMORY.md"):
        p = MEMORY_DIR / name
        if not p.exists():
            continue
        try:
            st = p.stat()
            updated = int(st.st_mtime * 1000)
            latest = max(latest, st.st_mtime)
        except Exception:
            updated = None
        files.append({"name": name, "path": str(p), "updated_at": updated, "facts": _parse_memory_file(p)})
    return {"files": files, "updated_at": int(latest * 1000) if latest else None}


class DotService:
    def __init__(self, state_dir: str | Path | None = None, hermes_base: str | None = None, api_key: str | None = None):
        self.state_dir = Path(state_dir) if state_dir else STATE_DEFAULT
        self.state_dir.mkdir(parents=True, exist_ok=True)
        self.state_file = self.state_dir / "dot.json"
        self.base = (hermes_base or HERMES_BASE).rstrip("/")
        self._api_key = api_key
        self._client = httpx.AsyncClient(trust_env=False, timeout=20.0)
        self._lock = asyncio.Lock()

    async def aclose(self) -> None:
        await self._client.aclose()

    def _key(self) -> str:
        return self._api_key if self._api_key is not None else _read_env_key("API_SERVER_KEY")

    def _headers(self) -> dict[str, str]:
        key = self._key()
        return {"Authorization": f"Bearer {key}"} if key else {}

    def _load_state(self) -> dict[str, Any]:
        try:
            data = json.loads(self.state_file.read_text(encoding="utf-8"))
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}

    def _save_state(self, data: dict[str, Any]) -> None:
        tmp = self.state_file.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        try:
            os.chmod(tmp, 0o600)
        except Exception:
            pass
        os.replace(tmp, self.state_file)

    async def _request(self, method: str, path: str, *, params=None, json_body=None, timeout: float = 12.0) -> tuple[int, dict[str, Any]]:
        try:
            r = await self._client.request(method, f"{self.base}{path}", params=params, json=json_body, headers=self._headers(), timeout=timeout)
        except Exception as exc:  # noqa: BLE001
            raise HTTPException(status_code=502, detail=f"Hermes 不可达：{type(exc).__name__}") from exc
        try:
            data = r.json()
        except Exception:
            data = {}
        return r.status_code, data if isinstance(data, dict) else {}

    async def health(self) -> bool:
        try:
            r = await self._client.get(f"{self.base}/v1/health", timeout=5.0)
            return r.status_code == 200
        except Exception:
            return False

    async def create_session(self, title: str | None = None) -> dict[str, Any]:
        now = int(time.time())
        base_title = (title or "Dot").strip()[:60] or "Dot"
        for attempt in range(4):
            cand = base_title if attempt == 0 else f"{base_title} · {time.strftime('%m-%d %H:%M:%S')} {os.urandom(2).hex()}"
            sid = f"api_nexus_dot_{now}_{os.urandom(3).hex()}"
            code, data = await self._request("POST", "/api/sessions", json_body={"id": sid, "title": cand, "source": "api_server"})
            if 200 <= code < 300:
                st = self._load_state()
                st.update({"session_id": sid, "title": cand, "created_at": _now_ms()})
                self._save_state(st)
                return {"id": sid, "title": cand, "created_at": st["created_at"]}
            raw_err = json.dumps(data, ensure_ascii=False)
            title_conflict = code == 409 or "invalid_title" in raw_err or "already in use" in raw_err
            if not title_conflict:
                detail = data.get("detail") or data.get("error") or data.get("message") or f"Hermes HTTP {code}"
                raise HTTPException(status_code=502, detail=str(detail)[:200])
        raise HTTPException(status_code=502, detail="Hermes 会话标题冲突，无法创建 Dot 会话")

    async def ensure_session(self, force_new: bool = False) -> dict[str, Any]:
        async with self._lock:
            st = self._load_state()
            sid = st.get("session_id")
            if not force_new and isinstance(sid, str) and sid:
                code, _ = await self._request("GET", f"/api/sessions/{sid}/messages", params={"limit": 1})
                if 200 <= code < 300:
                    return {"id": sid, "title": st.get("title") or "Dot", "created_at": st.get("created_at")}
            return await self.create_session()

    async def status(self) -> dict[str, Any]:
        online = await self.health()
        mem = await asyncio.to_thread(read_memory)
        out: dict[str, Any] = {
            "online": online, "agent": "hermes", "session_id": None, "session_title": None,
            "session_created_at": None, "memory": mem, "fetched_at": _now_ms(),
        }
        if online:
            try:
                sess = await self.ensure_session()
                out.update({"session_id": sess.get("id"), "session_title": sess.get("title"), "session_created_at": sess.get("created_at")})
            except HTTPException as exc:
                out["online"] = False
                out["error"] = str(exc.detail)
        else:
            st = self._load_state()
            out.update({"session_id": st.get("session_id"), "session_title": st.get("title"), "session_created_at": st.get("created_at")})
            out["error"] = "Hermes API Server 不可达"
        return out


def _build_briefing_items(tasks: dict[str, Any] | None, notifications: dict[str, Any] | None, attention: list[dict[str, Any]] | None) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    seen: set[str] = set()

    def add(item: dict[str, Any]) -> None:
        key = item.get("id") or f"{item.get('target', {}).get('type')}:{item.get('target', {}).get('id')}"
        if not key or key in seen:
            return
        seen.add(key)
        items.append(item)

    for a in attention or []:
        add(dict(a))
    for t in (tasks or {}).get("active") or []:
        tid = f"{t.get('agent')}:{t.get('id')}"
        add({
            "id": f"task:{tid}", "source": "nexus", "kind": "task", "severity": "info",
            "title": t.get("title") or "任务执行中",
            "what": t.get("stage") or t.get("detail") or "任务正在执行",
            "impact": f"{t.get('agent')} · {t.get('kind') or 'session'}",
            "resolved": False,
            "taiyi_actions": [],
            "need_user": False,
            "how_to_handle": "打开任务中心查看真实过程；需要时停止任务",
            "target": {"type": "task", "id": tid, "agent": t.get("agent")},
            "ts": t.get("updated_at") or t.get("started_at") or _now_ms(),
        })
    for n in (notifications or {}).get("items") or []:
        if not n.get("unread"):
            continue
        add({
            "id": f"notif:{n.get('id')}", "source": n.get("agent") or "nexus", "kind": "message",
            "severity": "warning" if n.get("kind") == "alert" else "info",
            "title": n.get("title") or "新消息",
            "what": n.get("detail") or "",
            "impact": "",
            "resolved": False,
            "taiyi_actions": [],
            "need_user": True,
            "how_to_handle": "打开消息中心查看并处理",
            "target": {"type": "message", "id": n.get("id")},
            "ts": n.get("time") or _now_ms(),
        })
    items.sort(key=lambda x: x.get("ts") or 0, reverse=True)
    return items[:50]


def build_router(
    auth_dependency=None,
    state_dir: str | Path | None = None,
    hermes_base: str | None = None,
    api_key: str | None = None,
    get_tasks: Callable[[], Awaitable[dict[str, Any]]] | None = None,
    get_notifications: Callable[[], Awaitable[dict[str, Any]]] | None = None,
    get_attention: Callable[[], Awaitable[list[dict[str, Any]]]] | None = None,
) -> APIRouter:
    deps = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter(prefix="/api/dot", tags=["dot"], dependencies=deps)
    svc = DotService(state_dir=state_dir, hermes_base=hermes_base, api_key=api_key)
    router._dot_service = svc  # type: ignore[attr-defined]

    async def _briefing_payload() -> dict[str, Any]:
        tasks = await get_tasks() if get_tasks is not None else None
        notifs = await get_notifications() if get_notifications is not None else None
        attention: list[dict[str, Any]] = []
        if get_attention is not None:
            try:
                got = await get_attention()
                if isinstance(got, dict):
                    attention = got.get("items") or []
                elif isinstance(got, list):
                    attention = got
            except Exception:
                attention = []
        items = _build_briefing_items(tasks, notifs, attention)
        active_count = len((tasks or {}).get("active") or [])
        scheduled_count = len((tasks or {}).get("scheduled") or [])
        attention_count = sum(1 for i in items if i.get("need_user"))
        summary = {
            "active_tasks": active_count,
            "scheduled_tasks": scheduled_count,
            "attention_count": attention_count,
        }
        return {"summary": summary, "items": items, "generated_at": _now_ms()}

    @router.get("/status")
    async def dot_status():
        st = await svc.status()
        try:
            br = await _briefing_payload()
            s = br.get("summary") or {}
            st["counts"] = {
                "active_tasks": s.get("active_tasks", 0),
                "scheduled_tasks": s.get("scheduled_tasks", 0),
                "attention": s.get("attention_count", 0),
            }
        except Exception:
            st.setdefault("counts", {"active_tasks": 0, "scheduled_tasks": 0, "attention": 0})
        return st

    @router.get("/memory")
    async def dot_memory():
        return await asyncio.to_thread(read_memory)

    @router.post("/sessions")
    async def dot_new_session(request: Request):
        try:
            body = await request.json()
        except Exception:
            body = {}
        title = body.get("title") if isinstance(body, dict) else None
        if not await svc.health():
            raise HTTPException(status_code=502, detail="Hermes API Server 不可达")
        sess = await svc.create_session(str(title) if title else None)
        return {"session": sess}

    @router.get("/briefing")
    async def dot_briefing():
        return await _briefing_payload()

    return router
