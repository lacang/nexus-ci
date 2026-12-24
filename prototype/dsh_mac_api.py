#!/usr/bin/env python3
"""天枢 Nexus · v0.4 DSH Mac 路由（经 Mac 桥访问桌面 DSH）

- 自包含 APIRouter，挂载到 /api/dsh-mac；不修改 server.py。
- 桥地址默认 http://172.17.0.1/dshmac，Bearer token 从 /opt/data/.dsh_bridge_token 读取。
- httpx 使用 trust_env=False，避免容器代理环境变量干扰。
- POST /tasks 创建 Mac 任务后，后台轮询桥任务事件并写入 emit_event（agent=dsh-mac，
  事件类型遵循 docs/28 第 10 节：task.created/stage/tool/deliverable/completed/failed/cancelled）。
- 导出 list_tasks()/get_task() 供任务中心复用；不打印、不回传任何 token/key。
"""
from __future__ import annotations

import asyncio
import hashlib
import hmac
import inspect
import json
import os
import re
import time
from pathlib import Path as FsPath
from typing import Any, Callable, Optional

import httpx
from fastapi import APIRouter, Body, Depends, HTTPException, Query, Request
from fastapi.responses import JSONResponse, Response, StreamingResponse

DEFAULT_BASE_URL = "http://172.17.0.1/dshmac"
DEFAULT_TOKEN_FILE = "/opt/data/.dsh_bridge_token"
AGENT = "dsh-mac"
DEVICE = "mac"
TASK_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._:-]{1,160}$")
CREDENTIAL_PARTS = {".ssh", ".dsh", ".codex", ".aws", ".gnupg", ".kube", ".netrc",
                    ".git-credentials", ".config", "keychains"}

# 模块级配置：由 build_router 更新，供 list_tasks()/get_task() 复用
_CONFIG: dict[str, Any] = {
    "base_url": DEFAULT_BASE_URL,
    "token_file": DEFAULT_TOKEN_FILE,
    "transport": None,
    "client_timeout": 10.0,
}


class BridgeError(Exception):
    """桥调用或本地校验错误；routes 统一转成 {error: ...} JSON。"""

    def __init__(self, status_code: int, detail: str):
        super().__init__(detail)
        self.status_code = status_code
        self.detail = detail


def _now_ms() -> int:
    return int(time.time() * 1000)


def _error(status_code: int, detail: str) -> JSONResponse:
    return JSONResponse(status_code=status_code, content={"error": detail})


def _read_token(token_file: str) -> Optional[str]:
    try:
        p = FsPath(token_file)
        if not p.is_file():
            return None
        tok = p.read_text(encoding="utf-8").strip()
        return tok or None
    except Exception:
        return None


def _make_client(cfg: dict[str, Any], timeout: float) -> httpx.AsyncClient:
    headers = {}
    tok = _read_token(cfg.get("token_file") or DEFAULT_TOKEN_FILE)
    if tok:
        headers["Authorization"] = "Bearer " + tok
    kwargs: dict[str, Any] = {
        "base_url": (cfg.get("base_url") or DEFAULT_BASE_URL).rstrip("/"),
        "headers": headers,
        "trust_env": False,
        "timeout": timeout,
        "follow_redirects": False,
    }
    if cfg.get("transport") is not None:
        kwargs["transport"] = cfg["transport"]
    return httpx.AsyncClient(**kwargs)


async def _bridge_request(cfg: dict[str, Any], method: str, path: str, *,
                          params: Optional[dict[str, Any]] = None,
                          body: Optional[dict[str, Any]] = None,
                          timeout: Optional[float] = None) -> httpx.Response:
    tok = _read_token(cfg.get("token_file") or DEFAULT_TOKEN_FILE)
    if not tok:
        raise BridgeError(503, "bridge_token_missing")
    try:
        async with _make_client(cfg, timeout or cfg.get("client_timeout") or 10.0) as client:
            resp = await client.request(method, path, params=params, json=body)
    except httpx.TimeoutException:
        raise BridgeError(504, "bridge_timeout")
    except httpx.HTTPError:
        raise BridgeError(502, "bridge_unavailable")
    except Exception:
        raise BridgeError(502, "bridge_unavailable")
    if resp.status_code >= 400:
        detail = None
        try:
            payload = resp.json()
            if isinstance(payload, dict):
                detail = payload.get("error") or payload.get("detail")
        except Exception:
            detail = None
        code = resp.status_code
        if code == 401:
            raise BridgeError(502, "bridge_auth_failed")
        if code >= 500:
            raise BridgeError(502, "bridge_error" if not detail else str(detail))
        raise BridgeError(code, str(detail or ("http_%s" % code)))
    return resp


async def _bridge_json(cfg: dict[str, Any], method: str, path: str, *,
                       params: Optional[dict[str, Any]] = None,
                       body: Optional[dict[str, Any]] = None,
                       timeout: Optional[float] = None) -> dict[str, Any]:
    resp = await _bridge_request(cfg, method, path, params=params, body=body, timeout=timeout)
    try:
        data = resp.json()
    except Exception:
        raise BridgeError(502, "bridge_bad_response")
    if not isinstance(data, dict):
        raise BridgeError(502, "bridge_bad_response")
    return data


# ---------- 默认鉴权（与 features_api 相同：校验 server.py 签名 Cookie） ----------

def _default_state_dir() -> FsPath:
    return FsPath(os.environ.get("NEXUS_STATE_DIR",
                                 str(FsPath(__file__).resolve().parent / ".state")))


def _verify_cookie(cookie: Optional[str]) -> bool:
    if not cookie or "." not in cookie:
        return False
    exp_s, mac = cookie.split(".", 1)
    try:
        exp = int(exp_s)
    except ValueError:
        return False
    if exp < time.time():
        return False
    try:
        secret = (_default_state_dir() / "secret").read_text(encoding="utf-8").strip()
    except Exception:
        return False
    if not secret:
        return False
    expected = hmac.new(secret.encode(), b"nexus:" + str(exp).encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(mac, expected)


async def require_auth(request: Request) -> None:
    if not _verify_cookie(request.cookies.get("nexus_session")):
        raise HTTPException(status_code=401, detail="未登录或登录已过期")


# ---------- 归一化与本地校验 ----------

def _guard_path(path: Any, *, required: bool = True) -> Optional[str]:
    if path is None or (isinstance(path, str) and path.strip() == ""):
        if required:
            raise BridgeError(400, "missing_path")
        return None
    if not isinstance(path, str) or "\x00" in path:
        raise BridgeError(400, "bad_path")
    p = path.strip()
    parts = p.replace("\\", "/").split("/")
    for part in parts:
        if part in ("", "."):
            continue
        if part == "..":
            raise BridgeError(403, "forbidden_path")
        if part.startswith(".") or part in CREDENTIAL_PARTS:
            raise BridgeError(403, "forbidden_path")
    return p


def _guard_upload_name(name: Any) -> str:
    if not isinstance(name, str):
        raise BridgeError(400, "invalid_name")
    n = name.strip()
    if (not n or len(n) > 180 or n in (".", "..") or "/" in n or "\\" in n
            or "\x00" in n or n.startswith(".")):
        raise BridgeError(400, "invalid_name")
    return n


def _norm_task(t: Any) -> dict[str, Any]:
    src = t if isinstance(t, dict) else {}
    out = {
        "id": src.get("id"),
        "title": src.get("title"),
        "prompt": src.get("prompt"),
        "status": src.get("status"),
        "created_at": src.get("created_at"),
        "started_at": src.get("started_at"),
        "finished_at": src.get("finished_at"),
        "cwd": src.get("cwd"),
        "exit_code": src.get("exit_code"),
        "output_excerpt": src.get("output_excerpt"),
        "error": src.get("error"),
    }
    if src.get("session_id") is not None:
        out["session_id"] = src.get("session_id")
    return out


def _norm_event(ev: Any) -> dict[str, Any]:
    src = ev if isinstance(ev, dict) else {}
    return {
        "seq": src.get("seq"),
        "ts": src.get("ts"),
        "type": src.get("type"),
        "text": src.get("text") if src.get("text") is not None else "",
    }


def _norm_tasks(data: dict[str, Any]) -> list[dict[str, Any]]:
    raw = data.get("tasks")
    if not isinstance(raw, list):
        return []
    return [_norm_task(t) for t in raw]


def _truncate(s: Any, n: int = 4000) -> str:
    if s is None:
        return ""
    if not isinstance(s, str):
        try:
            s = json.dumps(s, ensure_ascii=False)
        except Exception:
            s = str(s)
    return s[:n]


async def _call_emit(emit_event: Optional[Callable[..., Any]], etype: str, task_id: str,
                     data: dict[str, Any]) -> None:
    if emit_event is None:
        return
    try:
        res = emit_event(etype, AGENT, task_id, data)
        if inspect.isawaitable(res):
            await res
    except Exception:
        # 事件写入失败不能阻断桥任务轮询
        pass


def _task_state(state: dict[str, Any], task_id: str) -> dict[str, Any]:
    st = state["emitted"].get(task_id)
    if st is None:
        st = {"deliverable": False, "completed": False, "failed": False,
              "cancelled": False, "tools": {}, "started": False}
        state["emitted"][task_id] = st
    return st


async def _handle_bridge_event(ev: dict[str, Any], task_id: str, task: dict[str, Any],
                               emit_event: Optional[Callable[..., Any]],
                               state: dict[str, Any]) -> None:
    etype = ev.get("type") or "event"
    raw = ev.get("data") if isinstance(ev.get("data"), dict) else ev
    text = ev.get("text") if ev.get("text") is not None else ""
    st = _task_state(state, task_id)
    title = task.get("title") or (task.get("prompt") or "")[:80]
    if etype == "session":
        # session 事件里带 sessionId / cwd
        sid = raw.get("sessionId")
        await _call_emit(emit_event, "task.stage", task_id, {
            "stage": "执行中", "detail": ("会话 " + str(sid)) if sid else "已建立会话",
        })
    elif etype == "status":
        phase = raw.get("phase")
        if phase == "turn_start":
            turn = raw.get("turn")
            await _call_emit(emit_event, "task.stage", task_id, {
                "stage": "第 %s 轮执行中" % (turn if turn is not None else "?"),
                "detail": "turn_start", "turn": turn,
            })
        elif phase == "turn_end":
            reason = raw.get("reason")
            if isinstance(reason, dict):
                reason_txt = reason.get("kind") or reason.get("reason") or ""
            else:
                reason_txt = str(reason or "")
            await _call_emit(emit_event, "task.stage", task_id, {
                "stage": "本轮结束" + ((" · " + reason_txt) if reason_txt else ""),
                "detail": "turn_end" if not reason_txt else "turn_end:" + reason_txt,
            })
    elif etype == "tool_call":
        name = raw.get("tool") or raw.get("name") or "工具"
        call_id = raw.get("callId") or raw.get("call_id") or raw.get("id")
        if call_id:
            st["tools"][str(call_id)] = name
        detail = None
        if raw.get("input") is not None:
            detail = _truncate(raw.get("input"), 300)
        payload = {"phase": "started", "name": name}
        if detail:
            payload["detail"] = detail
        if call_id:
            payload["call_id"] = call_id
        if ev.get("seq") is not None:
            payload["seq"] = ev.get("seq")
        await _call_emit(emit_event, "task.tool", task_id, payload)
    elif etype == "tool_result":
        call_id = raw.get("callId") or raw.get("call_id") or raw.get("id")
        name = st["tools"].get(str(call_id)) if call_id else None
        name = name or raw.get("tool") or raw.get("name") or "工具"
        is_error = (raw.get("status") == "error") or bool(raw.get("error"))
        detail = None
        if raw.get("error") is not None:
            detail = _truncate(raw.get("error"), 300)
        elif raw.get("result") is not None:
            detail = _truncate(raw.get("result"), 300)
        payload = {"phase": "failed" if is_error else "completed", "name": name}
        if detail:
            payload["detail"] = detail
        if call_id:
            payload["call_id"] = call_id
        if ev.get("seq") is not None:
            payload["seq"] = ev.get("seq")
        payload["is_error"] = is_error
        await _call_emit(emit_event, "task.tool", task_id, payload)
    elif etype == "final":
        final_text = raw.get("text") if raw.get("text") is not None else text
        if final_text and not st["deliverable"]:
            st["deliverable"] = True
            await _call_emit(emit_event, "task.deliverable", task_id, {
                "name": "回复", "text": _truncate(final_text, 8000),
            })
    # text / thinking / error / 其他事件不单独发；最终状态由 task JSON 决定


async def _emit_terminal(task_id: str, task: dict[str, Any],
                         emit_event: Optional[Callable[..., Any]],
                         state: dict[str, Any]) -> None:
    st = _task_state(state, task_id)
    status = task.get("status")
    title = task.get("title") or (task.get("prompt") or "")[:80]
    if status == "completed":
        if not st["deliverable"] and task.get("output_excerpt"):
            st["deliverable"] = True
            await _call_emit(emit_event, "task.deliverable", task_id, {
                "name": "回复", "text": _truncate(task.get("output_excerpt"), 8000),
            })
        if not st["completed"]:
            st["completed"] = True
            ev = _truncate(task.get("output_excerpt"), 1000) or ("exit_code=%s" % task.get("exit_code"))
            await _call_emit(emit_event, "task.completed", task_id, {
                "title": title, "stage": "已完成", "evidence": ev,
            })
    elif status == "failed":
        if not st["failed"]:
            st["failed"] = True
            reason = task.get("error") or ("exit_code=%s" % task.get("exit_code"))
            evidence = _truncate(task.get("error") or task.get("output_excerpt"), 1000) or "dsh headless failed"
            await _call_emit(emit_event, "task.failed", task_id, {
                "title": title, "reason": _truncate(reason, 500), "evidence": evidence,
            })
    elif status == "cancelled":
        if not st["cancelled"]:
            st["cancelled"] = True
            local = task_id in state["cancel_requested"]
            await _call_emit(emit_event, "task.cancelled", task_id, {
                "reason": "user_cancelled" if local else "remote_cancelled",
                "source": "nexus" if local else AGENT,
            })


async def _poll_task(task_id: str, cfg: dict[str, Any],
                     emit_event: Optional[Callable[..., Any]],
                     state: dict[str, Any], poll_interval: float,
                     max_poll_seconds: float) -> None:
    cursor = 0
    err_count = 0
    deadline = time.monotonic() + max_poll_seconds
    try:
        while True:
            if time.monotonic() > deadline:
                st = _task_state(state, task_id)
                if not st["failed"]:
                    st["failed"] = True
                    await _call_emit(emit_event, "task.failed", task_id, {
                        "title": "", "reason": "nexus_poll_timeout",
                        "evidence": "Nexus 轮询超时，未取得任务终态",
                    })
                return
            try:
                data = await _bridge_json(
                    cfg, "GET", "/v2/tasks/%s" % task_id,
                    params={"after": cursor}, timeout=cfg.get("client_timeout") or 10.0,
                )
                err_count = 0
            except BridgeError as e:
                err_count += 1
                if err_count >= 20:
                    st = _task_state(state, task_id)
                    if not st["failed"]:
                        st["failed"] = True
                        await _call_emit(emit_event, "task.failed", task_id, {
                            "title": "", "reason": e.detail,
                            "evidence": "Nexus 无法访问 Mac 桥",
                        })
                    return
                await asyncio.sleep(poll_interval)
                continue
            task = _norm_task(data.get("task"))
            events = data.get("events") if isinstance(data.get("events"), list) else []
            for ev in events:
                if not isinstance(ev, dict):
                    continue
                try:
                    seq = int(ev.get("seq") or 0)
                except Exception:
                    seq = 0
                if seq > cursor:
                    cursor = seq
                await _handle_bridge_event(ev, task_id, task, emit_event, state)
            status = task.get("status")
            if status in ("completed", "failed", "cancelled"):
                await _emit_terminal(task_id, task, emit_event, state)
                return
            await asyncio.sleep(poll_interval)
    except asyncio.CancelledError:
        raise
    finally:
        state["pollers"].pop(task_id, None)


def _start_poller(task_id: str, cfg: dict[str, Any], emit_event: Optional[Callable[..., Any]],
                  state: dict[str, Any], poll_interval: float,
                  max_poll_seconds: float) -> None:
    if task_id in state["pollers"]:
        return
    try:
        loop = asyncio.get_running_loop()
    except RuntimeError:
        return
    t = loop.create_task(_poll_task(task_id, cfg, emit_event, state, poll_interval, max_poll_seconds))
    state["pollers"][task_id] = t

    def _done(_t: asyncio.Task) -> None:
        if state["pollers"].get(task_id) is _t:
            state["pollers"].pop(task_id, None)
    t.add_done_callback(_done)


# ---------- 模块级复用函数（任务中心用） ----------

async def list_tasks(limit: int = 50) -> list[dict[str, Any]]:
    """读取 Mac 桥任务列表，返回 Task 字典列表（字段按契约归一）。

    桥不可用/鉴权失败时抛 BridgeError（含 status_code/detail），调用方可捕获。
    """
    data = await _bridge_json(_CONFIG, "GET", "/v2/tasks", params={"limit": int(limit)})
    return _norm_tasks(data)


async def get_task(task_id: str, after: int = 0) -> dict[str, Any]:
    """读取单个 Mac 任务及 after 之后的事件，返回 {task, events}。"""
    if not TASK_ID_RE.match(task_id or ""):
        raise BridgeError(400, "bad_task_id")
    data = await _bridge_json(_CONFIG, "GET", "/v2/tasks/%s" % task_id,
                              params={"after": int(after)})
    events = data.get("events") if isinstance(data.get("events"), list) else []
    return {"task": _norm_task(data.get("task")),
            "events": [_norm_event(e) for e in events]}


def build_router(base_url: str = DEFAULT_BASE_URL, token_file: str = DEFAULT_TOKEN_FILE,
                 auth_dependency: Optional[Callable[..., Any]] = None,
                 emit_event: Optional[Callable[..., Any]] = None,
                 *, transport: Optional[httpx.AsyncBaseTransport] = None,
                 poll_interval: float = 0.4,
                 max_poll_seconds: float = 1200.0,
                 client_timeout: float = 10.0) -> APIRouter:
    """构建 /api/dsh-mac 路由。server.py 只需 include_router(router) 即可。"""
    global _CONFIG
    cfg: dict[str, Any] = {
        "base_url": base_url or DEFAULT_BASE_URL,
        "token_file": token_file or DEFAULT_TOKEN_FILE,
        "transport": transport,
        "client_timeout": client_timeout,
    }
    _CONFIG = cfg
    state: dict[str, Any] = {"pollers": {}, "emitted": {}, "cancel_requested": set()}
    auth_dep = auth_dependency or require_auth
    router = APIRouter(prefix="/api/dsh-mac", tags=["dsh-mac"],
                       dependencies=[Depends(auth_dep)])

    @router.get("/status")
    async def status() -> dict[str, Any]:
        base = {
            "online": False,
            "host": None,
            "os": None,
            "bridge": {"ok": False, "version": None},
            "dsh": {"running": False, "version": None, "cli_path": None, "profile": None},
            "codex": {"version": None, "auth": None},
            "workspaces_count": 0,
            "capabilities": [],
            "fetched_at": _now_ms(),
        }
        try:
            data = await _bridge_json(cfg, "GET", "/v2/status", timeout=12.0)
        except BridgeError as e:
            base["error"] = e.detail
            return base
        out = dict(base)
        out.update({k: v for k, v in data.items() if v is not None})
        if not isinstance(out.get("bridge"), dict):
            out["bridge"] = {"ok": False, "version": None}
        if not isinstance(out.get("dsh"), dict):
            out["dsh"] = base["dsh"]
        if not isinstance(out.get("codex"), dict):
            out["codex"] = base["codex"]
        if not isinstance(out.get("capabilities"), list):
            out["capabilities"] = []
        if not out.get("fetched_at"):
            out["fetched_at"] = _now_ms()
        out["online"] = True
        return out

    @router.get("/workspaces")
    async def workspaces():
        try:
            data = await _bridge_json(cfg, "GET", "/v2/workspaces")
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        raw = data.get("workspaces") if isinstance(data.get("workspaces"), list) else []
        items = []
        for w in raw:
            if not isinstance(w, dict):
                continue
            items.append({"path": w.get("path"), "title": w.get("title"),
                          "exists": bool(w.get("exists"))})
        return {"workspaces": items}

    @router.get("/directories")
    async def directories(path: Optional[str] = Query(None)):
        try:
            p = _guard_path(path, required=False)
            params = {"path": p} if p is not None else None
            data = await _bridge_json(cfg, "GET", "/v2/directories", params=params)
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        return {
            "path": data.get("path"),
            "parent": data.get("parent") if data.get("parent") else None,
            "dirs": data.get("dirs") if isinstance(data.get("dirs"), list) else [],
            "files": data.get("files") if isinstance(data.get("files"), list) else [],
        }

    @router.get("/files")
    async def files(path: Optional[str] = Query(None)):
        try:
            p = _guard_path(path, required=True)
            data = await _bridge_json(cfg, "GET", "/v2/files", params={"path": p})
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        return {
            "path": data.get("path"),
            "name": data.get("name"),
            "size": data.get("size"),
            "mime": data.get("mime"),
            "content": data.get("content"),
            "encoding": data.get("encoding") or "utf-8",
            "truncated": bool(data.get("truncated")),
        }

    @router.get("/files/download")
    async def files_download(path: Optional[str] = Query(None)):
        try:
            p = _guard_path(path, required=True)
            resp = await _bridge_request(cfg, "GET", "/v2/files/download",
                                         params={"path": p}, timeout=client_timeout)
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        headers = {}
        cd = resp.headers.get("content-disposition")
        if cd:
            headers["Content-Disposition"] = cd
        return Response(content=resp.content,
                        media_type=resp.headers.get("content-type") or "application/octet-stream",
                        headers=headers)

    @router.post("/files/upload")
    async def files_upload(payload: dict[str, Any] = Body(...)):
        try:
            if not isinstance(payload, dict):
                raise BridgeError(400, "bad_request")
            name = _guard_upload_name(payload.get("name"))
            content = payload.get("content_base64")
            if not isinstance(content, str):
                raise BridgeError(400, "bad_base64")
            data = await _bridge_json(cfg, "POST", "/v2/files/upload",
                                      body={"name": name, "content_base64": content},
                                      timeout=max(20.0, client_timeout))
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        return {"ok": bool(data.get("ok")), "path": data.get("path"), "size": data.get("size")}

    @router.get("/sessions")
    async def sessions(limit: int = Query(30, ge=1, le=100)):
        try:
            data = await _bridge_json(cfg, "GET", "/v2/sessions", params={"limit": limit})
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        raw = data.get("sessions") if isinstance(data.get("sessions"), list) else []
        out = []
        for s in raw:
            if not isinstance(s, dict):
                continue
            out.append({
                "id": s.get("id"), "title": s.get("title"),
                "updated_at": s.get("updated_at"), "created_at": s.get("created_at"),
                "cwd": s.get("cwd"), "source": s.get("source") or "dsh",
            })
        res: dict[str, Any] = {"sessions": out}
        if data.get("note"):
            res["note"] = data.get("note")
        return res

    @router.get("/schedules")
    async def schedules():
        try:
            data = await _bridge_json(cfg, "GET", "/v2/schedules")
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        raw = data.get("items") if isinstance(data.get("items"), list) else []
        items = []
        for it in raw:
            if not isinstance(it, dict):
                continue
            items.append({
                "name": it.get("name"), "source": it.get("source"),
                "schedule": it.get("schedule"), "status": it.get("status"),
                "last_exit": it.get("last_exit"), "path": it.get("path"),
            })
        return {"items": items}

    @router.get("/models")
    async def models():
        try:
            data = await _bridge_json(cfg, "GET", "/v2/models")
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        raw = data.get("models") if isinstance(data.get("models"), list) else []
        out = []
        for m in raw:
            if not isinstance(m, dict):
                continue
            out.append({"id": m.get("id"), "name": m.get("name") or m.get("id"),
                        "provider": m.get("provider")})
        res: dict[str, Any] = {"models": out, "default": data.get("default")}
        if data.get("default_provider"):
            res["default_provider"] = data.get("default_provider")
        if data.get("note"):
            res["note"] = data.get("note")
        return res

    @router.get("/tasks")
    async def tasks_get(limit: int = Query(50, ge=1, le=200)):
        try:
            data = await _bridge_json(cfg, "GET", "/v2/tasks", params={"limit": limit})
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        res: dict[str, Any] = {"tasks": _norm_tasks(data)}
        if data.get("note"):
            res["note"] = data.get("note")
        return res

    @router.post("/tasks")
    async def tasks_create(payload: dict[str, Any] = Body(...)):
        try:
            if not isinstance(payload, dict):
                raise BridgeError(400, "bad_request")
            prompt = payload.get("prompt")
            if not isinstance(prompt, str) or not prompt.strip():
                raise BridgeError(400, "empty_prompt")
            body: dict[str, Any] = {"prompt": prompt}
            if payload.get("cwd") is not None:
                body["cwd"] = _guard_path(payload.get("cwd"), required=True)
            if payload.get("session_id") is not None:
                sid = payload.get("session_id")
                if not isinstance(sid, str) or not SESSION_ID_RE.match(sid.strip()):
                    raise BridgeError(400, "invalid_session_id")
                body["session_id"] = sid.strip()
            if payload.get("timeout") is not None:
                try:
                    body["timeout"] = int(payload.get("timeout"))
                except Exception:
                    raise BridgeError(400, "invalid_timeout")
            data = await _bridge_json(cfg, "POST", "/v2/tasks", body=body,
                                      timeout=max(15.0, client_timeout))
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        task = _norm_task(data.get("task"))
        tid = task.get("id")
        if not tid:
            return _error(502, "bridge_bad_response")
        await _call_emit(emit_event, "task.created", str(tid), {
            "title": task.get("title") or " ".join(prompt.splitlines()[0].split())[:80],
            "goal": prompt[:500],
            "agent": AGENT,
            "device": DEVICE,
            "stage": "已提交",
            "source": "nexus-dsh-mac",
        })
        _start_poller(str(tid), cfg, emit_event, state, poll_interval, max_poll_seconds)
        return {"task": task}

    @router.get("/tasks/{task_id}")
    async def tasks_detail(task_id: str, after: int = Query(0, ge=0)):
        try:
            if not TASK_ID_RE.match(task_id or ""):
                raise BridgeError(400, "bad_task_id")
            data = await _bridge_json(cfg, "GET", "/v2/tasks/%s" % task_id,
                                      params={"after": after})
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        events = data.get("events") if isinstance(data.get("events"), list) else []
        return {"task": _norm_task(data.get("task")),
                "events": [_norm_event(e) for e in events]}

    @router.post("/tasks/{task_id}/cancel")
    async def tasks_cancel(task_id: str):
        try:
            if not TASK_ID_RE.match(task_id or ""):
                raise BridgeError(400, "bad_task_id")
            data = await _bridge_json(cfg, "POST", "/v2/tasks/%s/cancel" % task_id, body={})
        except BridgeError as e:
            return _error(e.status_code, e.detail)
        ok = bool(data.get("ok"))
        if ok:
            state["cancel_requested"].add(task_id)
            _start_poller(task_id, cfg, emit_event, state, poll_interval, max_poll_seconds)
        res: dict[str, Any] = {"ok": ok}
        if data.get("detail"):
            res["detail"] = data.get("detail")
        return res

    @router.get("/tasks/{task_id}/stream")
    async def tasks_stream(task_id: str, request: Request, after: int = Query(0, ge=0)):
        if not TASK_ID_RE.match(task_id or ""):
            return _error(400, "bad_task_id")

        async def gen():
            cursor = after
            loops = 0
            while True:
                if await request.is_disconnected():
                    break
                try:
                    data = await _bridge_json(
                        cfg, "GET", "/v2/tasks/%s" % task_id,
                        params={"after": cursor}, timeout=cfg.get("client_timeout") or 10.0,
                    )
                except BridgeError as e:
                    yield "data: %s\n\n" % json.dumps(
                        {"type": "error", "error": e.detail}, ensure_ascii=False)
                    break
                task = _norm_task(data.get("task"))
                events = data.get("events") if isinstance(data.get("events"), list) else []
                for ev in events:
                    if not isinstance(ev, dict):
                        continue
                    try:
                        seq = int(ev.get("seq") or 0)
                    except Exception:
                        seq = 0
                    if seq > cursor:
                        cursor = seq
                    yield "data: %s\n\n" % json.dumps(
                        {"type": "event", "event": _norm_event(ev)}, ensure_ascii=False)
                if task.get("status") in ("completed", "failed", "cancelled"):
                    yield "data: %s\n\n" % json.dumps(
                        {"type": "done", "task": task}, ensure_ascii=False)
                    break
                loops += 1
                if loops % 20 == 0:
                    yield ": ping\n\n"
                await asyncio.sleep(poll_interval)

        return StreamingResponse(gen(), media_type="text/event-stream", headers={
            "Cache-Control": "no-cache",
            "X-Accel-Buffering": "no",
            "Connection": "keep-alive",
        })

    return router


__all__ = ["build_router", "list_tasks", "get_task", "BridgeError", "require_auth"]
