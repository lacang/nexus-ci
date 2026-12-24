"""天枢 Nexus v0.4 · DSH Server 完整能力代理（本机 DSH /m/api，x-mobile-token 鉴权）。

只做真实转发与最小归一；不缓存会话状态，不新建第二套数据。
路由统一挂 `Depends(require_auth)`。导出 `build_router()` 由 server.py 挂载。
"""
from __future__ import annotations

import os
import time
from pathlib import Path
from typing import Any

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query, Request

DSH_HOME = Path(os.environ.get("DSH_HOME", "/opt/data/.dsh"))
DSH_BASE = os.environ.get("NEXUS_DSH_BASE", "http://127.0.0.1:3080").rstrip("/")
TOKEN_FILE = DSH_HOME / "mobile-remote" / "auth-token"

# 绝不允许经 Nexus 读取的凭据/密钥路径（前缀或文件名匹配）
_SECRET_PREFIXES = (
    "/opt/data/.ssh",
    "/opt/data/.dsh",
    "/opt/data/.env",
    "/opt/data/.nexus_pass",
    "/opt/data/.github_token",
    "/opt/data/.git-credentials",
    "/opt/data/.ag_server_pass",
    "/opt/data/.credentials.md",
    "/opt/data/.dsh_bridge_token",
    "/opt/data/nexus/prototype/.state",
    "/opt/data/.basic-memory",
    "/root/.ssh",
    "/etc/shadow",
)
_SECRET_BASENAMES = {
    ".env", ".env.bak", ".credentials.md", ".git-credentials", ".github_token",
    ".nexus_pass", ".dsh_bridge_token", ".ag_server_pass", ".askpass_helper",
    ".ag_askpass.sh", "_wm_askpass.sh", "auth.json", "auth-token",
}
_SECRET_SUFFIXES = ("_key", "_token", ".pem", ".key", "id_rsa", "id_ed25519", "id_vault")


def _bad_name(name: str) -> bool:
    base = os.path.basename(name).lower()
    if base in _SECRET_BASENAMES or base in (".credentials.yaml", ".credentials.yml"):
        return True
    if any(base.endswith(s) for s in _SECRET_SUFFIXES):
        return True
    return False


def _is_secret_path(path: str) -> bool:
    try:
        p = os.path.normpath(path)
    except Exception:
        return True
    if not p.startswith("/"):
        return True
    for pref in _SECRET_PREFIXES:
        if p == pref or p.startswith(pref + "/"):
            return True
    if _bad_name(p):
        return True
    if "/.ssh/" in p or "/.dsh/" in p or "/.codex/" in p or "/.aws/" in p:
        return True
    return False


def _token() -> str:
    try:
        return TOKEN_FILE.read_text(encoding="utf-8").strip()
    except Exception:
        return ""


class DshServerClient:
    """对本机 DSH `/m/api` 的最小异步客户端（供路由与 server.py 共用）。"""

    def __init__(self, base_url: str | None = None, token: str | None = None, transport: httpx.AsyncBaseTransport | None = None):
        self.base_url = (base_url or DSH_BASE).rstrip("/")
        self._token = token
        self._client = httpx.AsyncClient(trust_env=False, timeout=15.0, transport=transport)

    def _headers(self) -> dict[str, str]:
        tok = self._token if self._token is not None else _token()
        return {"x-mobile-token": tok} if tok else {}

    async def aclose(self) -> None:
        await self._client.aclose()

    async def get_json(self, path: str, params: dict[str, Any] | None = None, timeout: float = 15.0) -> dict[str, Any]:
        try:
            r = await self._client.get(f"{self.base_url}{path}", params=params, headers=self._headers(), timeout=timeout)
        except Exception as exc:  # noqa: BLE001
            raise HTTPException(status_code=502, detail=f"DSH 不可达：{type(exc).__name__}") from exc
        try:
            data = r.json()
        except Exception:
            data = {}
        if r.status_code >= 400:
            detail = data.get("detail") or data.get("error") or f"DSH HTTP {r.status_code}"
            raise HTTPException(status_code=r.status_code if r.status_code in (400, 404, 408, 409) else 502, detail=str(detail))
        return data if isinstance(data, dict) else {"data": data}

    async def post_json(self, path: str, body: dict[str, Any], timeout: float = 20.0) -> dict[str, Any]:
        try:
            r = await self._client.post(f"{self.base_url}{path}", json=body, headers=self._headers(), timeout=timeout)
        except Exception as exc:  # noqa: BLE001
            raise HTTPException(status_code=502, detail=f"DSH 不可达：{type(exc).__name__}") from exc
        try:
            data = r.json()
        except Exception:
            data = {}
        if r.status_code >= 400 or data.get("ok") is False:
            detail = data.get("detail") or data.get("error") or f"DSH HTTP {r.status_code}"
            raise HTTPException(status_code=r.status_code if r.status_code in (400, 404, 409) else 502, detail=str(detail))
        return data if isinstance(data, dict) else {}

    async def get_bytes(self, path: str, params: dict[str, Any] | None = None, max_bytes: int = 1_048_576) -> tuple[bytes, dict[str, str], int]:
        try:
            async with self._client.stream("GET", f"{self.base_url}{path}", params=params, headers=self._headers(), timeout=20.0) as r:
                if r.status_code >= 400:
                    body = await r.aread()
                    try:
                        detail = httpx.Response(200, content=body).json()
                        msg = detail.get("detail") or detail.get("error") or f"DSH HTTP {r.status_code}"
                    except Exception:
                        msg = f"DSH HTTP {r.status_code}"
                    raise HTTPException(status_code=404 if r.status_code == 404 else 502, detail=str(msg))
                chunks: list[bytes] = []
                total = 0
                async for chunk in r.aiter_bytes():
                    total += len(chunk)
                    if total > max_bytes:
                        raise HTTPException(status_code=400, detail="file_too_large")
                    chunks.append(chunk)
                return b"".join(chunks), dict(r.headers), r.status_code
        except HTTPException:
            raise
        except Exception as exc:  # noqa: BLE001
            raise HTTPException(status_code=502, detail=f"DSH 不可达：{type(exc).__name__}") from exc


def _normalize_dir_listing(raw: dict[str, Any], requested: str) -> dict[str, Any]:
    dirs_raw = raw.get("dirs") or []
    dirs: list[dict[str, str]] = []
    for d in dirs_raw:
        if isinstance(d, dict):
            name = d.get("name")
            path = d.get("path") or (f"{requested.rstrip('/')}/{name}" if requested != "/" else f"/{name}")
            dirs.append({"name": str(name), "path": str(path)})
        elif isinstance(d, str):
            if _bad_name(d) or d.lower() in (".ssh", ".dsh", ".codex", ".aws", ".git"):
                continue
            name = d
            path = f"/{name}" if requested == "/" else f"{requested.rstrip('/')}/{name}"
            dirs.append({"name": name, "path": path})
    entries = raw.get("fileEntries")
    files: list[dict[str, Any]] = []
    if isinstance(entries, list) and entries:
        for e in entries:
            if not isinstance(e, dict):
                continue
            name = str(e.get("name") or "")
            if not name or _bad_name(name):
                continue
            path = f"/{name}" if requested == "/" else f"{requested.rstrip('/')}/{name}"
            files.append({"name": name, "path": path, "size": e.get("size"), "mtime_ms": e.get("mtimeMs") if e.get("mtimeMs") is not None else e.get("mtime_ms"), "mime": e.get("mime") or e.get("mimeType")})
    else:
        for name in raw.get("files") or []:
            if not isinstance(name, str) or not name or _bad_name(name):
                continue
            path = f"/{name}" if requested == "/" else f"{requested.rstrip('/')}/{name}"
            files.append({"name": name, "path": path, "size": None, "mtime_ms": None, "mime": None})
    parent = "/" if requested == "/" else os.path.dirname(requested.rstrip("/")) or "/"
    return {"path": raw.get("path") or requested, "parent": parent, "dirs": dirs, "files": files}


def build_router(auth_dependency=None, client: DshServerClient | None = None) -> APIRouter:
    deps = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter(prefix="/api/dsh-server", tags=["dsh-server"], dependencies=deps)
    cli = client or DshServerClient()
    _status_cache: dict[str, Any] = {"at": 0.0, "data": None}

    @router.get("/status")
    async def status():
        now = time.time()
        if _status_cache["data"] is not None and now - _status_cache["at"] < 10:
            return _status_cache["data"]
        out: dict[str, Any] = {"online": False, "version": None, "plugin_version": None, "workspaces_count": 0, "sessions_count": 0, "capabilities": [], "fetched_at": int(now * 1000)}
        try:
            boot = await cli.get_json("/m/api/bootstrap", timeout=8.0)
            out["online"] = True
            plugin = boot.get("plugin") if isinstance(boot.get("plugin"), dict) else {}
            out["plugin_version"] = plugin.get("version")
            feats = boot.get("features") if isinstance(boot.get("features"), list) else []
            out["capabilities"] = [str(f) for f in feats]
            ws = await cli.get_json("/m/api/workspaces", timeout=8.0)
            out["workspaces_count"] = len(ws.get("workspaces") or [])
            sess = await cli.get_json("/m/api/sessions", timeout=8.0)
            out["sessions_count"] = len(sess.get("sessions") or [])
        except HTTPException as exc:
            out["error"] = str(exc.detail)
        except Exception as exc:  # noqa: BLE001
            out["error"] = f"{type(exc).__name__}"
        _status_cache.update(at=now, data=out)
        return out

    @router.get("/workspaces")
    async def workspaces():
        raw = await cli.get_json("/m/api/workspaces")
        out = []
        for w in raw.get("workspaces") or []:
            if not isinstance(w, dict):
                continue
            out.append({
                "id": w.get("id"), "path": w.get("path"), "title": w.get("title") or w.get("path"),
                "session_ids": w.get("sessionIds") if isinstance(w.get("sessionIds"), list) else [],
            })
        return {"workspaces": out}

    @router.get("/directories")
    async def directories(path: str = Query("/")):
        if not path.startswith("/") or ".." in path.split("/"):
            raise HTTPException(status_code=400, detail="bad_path")
        if _is_secret_path(path):
            raise HTTPException(status_code=403, detail="protected_path")
        raw = await cli.get_json("/m/api/directories", {"path": path})
        return _normalize_dir_listing(raw, path)

    @router.get("/files")
    async def read_file(path: str = Query(...)):
        if not path.startswith("/") or ".." in path.split("/"):
            raise HTTPException(status_code=400, detail="bad_path")
        if _is_secret_path(path):
            raise HTTPException(status_code=403, detail="protected_path")
        content, headers, _ = await cli.get_bytes("/m/api/files", {"path": path})
        size = len(content)
        if size > 1_048_576:
            raise HTTPException(status_code=400, detail="file_too_large")
        if b"\x00" in content[:8192]:
            raise HTTPException(status_code=400, detail="binary_or_too_large")
        try:
            text = content.decode("utf-8")
        except UnicodeDecodeError:
            raise HTTPException(status_code=400, detail="binary_or_too_large")
        ctype = (headers.get("content-type") or headers.get("Content-Type") or "").split(";")[0].strip()
        return {
            "path": path, "name": os.path.basename(path), "size": size,
            "mime": ctype or None, "content": text, "encoding": "utf-8", "truncated": False,
        }

    @router.get("/models")
    async def models():
        raw = await cli.get_json("/m/api/catalog", timeout=20.0)
        groups: dict[str, list[dict[str, Any]]] = {}
        for m in raw.get("models") or []:
            if not isinstance(m, dict):
                continue
            prov = str(m.get("provider") or "unknown")
            item: dict[str, Any] = {"id": m.get("id"), "name": m.get("name") or m.get("id")}
            if m.get("contextWindow") is not None:
                item["context_window"] = m.get("contextWindow")
            reasoning = m.get("reasoning")
            if isinstance(reasoning, dict):
                item["reasoning"] = {
                    "efforts": [e.get("id") for e in reasoning.get("efforts") or [] if isinstance(e, dict)],
                    "default": reasoning.get("defaultEffort"),
                }
            groups.setdefault(prov, []).append(item)
        defaults = raw.get("defaults") if isinstance(raw.get("defaults"), dict) else {}
        return {
            "default": {"provider": defaults.get("provider"), "model": defaults.get("model"), "reasoning_effort": defaults.get("reasoningEffort")},
            "groups": [{"provider": p, "models": ms} for p, ms in groups.items()],
            "reasoning_efforts": raw.get("reasoningEfforts") or [],
            "count": sum(len(v) for v in groups.values()),
        }

    @router.get("/sessions/{sid}/config")
    async def session_config(sid: str):
        return await cli.get_json("/m/api/session-config", {"sessionId": sid})

    @router.post("/sessions/{sid}/config")
    async def set_session_config(sid: str, request: Request):
        try:
            body = await request.json()
        except Exception:
            body = {}
        payload: dict[str, Any] = {"sessionId": sid}
        if body.get("provider") is not None or body.get("model") is not None:
            if not body.get("provider") or not body.get("model"):
                raise HTTPException(status_code=400, detail="provider and model required together")
            payload["provider"] = str(body["provider"])
            payload["model"] = str(body["model"])
        if body.get("reasoning_effort") is not None:
            payload["reasoningEffort"] = str(body["reasoning_effort"])
        if body.get("reset_reasoning_effort") is True:
            payload["resetReasoningEffort"] = True
        if len(payload) == 1:
            raise HTTPException(status_code=400, detail="empty_update")
        return await cli.post_json("/m/api/session-config", payload)

    @router.get("/schedules")
    async def schedules():
        raw = await cli.get_json("/m/api/schedules")
        items = []
        for s in raw.get("items") or []:
            if not isinstance(s, dict):
                continue
            timing = s.get("timing") if isinstance(s.get("timing"), dict) else {}
            rrule = timing.get("rrule") or ""
            items.append({
                "id": s.get("id"),
                "title": s.get("title") or s.get("id"),
                "status": s.get("status"),
                "enabled": s.get("status") == "active",
                "running": bool(s.get("running")),
                "schedule": (rrule.splitlines()[-1] if rrule else timing.get("kind")) or None,
                "next_run_at": s.get("nextAt"),
                "last_run_at": (s.get("lastDelivery") or {}).get("deliveredAt") if isinstance(s.get("lastDelivery"), dict) else None,
            })
        return {"items": items}

    @router.get("/usage")
    async def usage(sessionId: str = Query(...)):
        raw = await cli.get_json("/m/api/usage", {"sessionId": sessionId}, timeout=10.0)
        return {"usage": raw.get("usage")}

    return router
