#!/usr/bin/env python3
"""天枢 Nexus v0.4 · Codex 独立入口路由（FastAPI APIRouter）。

设计约束：
- 不修改 server.py，由主程序 `app.include_router(build_router(...))` 接入。
- 复用 prototype/adapters/codex_adapter.py（SSH 到 Codex 主机上的 app-server）。
- 适配器调用是同步阻塞的：所有上游调用放到线程执行；SSE 用后台线程 +
  asyncio.Queue 实时转发适配器回调，不阻塞事件循环。
- 同一时刻只允许一个活动轮次，并发消息请求返回 409 {"error":"busy"}。
- 本地 transcript 只记录 Nexus 发起的轮次，落盘 .state/codex_chats.json
  （0600，临时文件 + os.replace 原子替换）。
- 所有错误/状态文本经 adapter.sanitize 清洗；消息正文做邮箱/令牌脱敏，
  保留换行与代码格式。不读取、不输出任何凭据值。
"""
from __future__ import annotations

import asyncio
import inspect
import json
import os
import re
import threading
import time
import uuid
from pathlib import Path
from typing import Any

from fastapi import APIRouter, Depends, Request
from fastapi.responses import JSONResponse, StreamingResponse

try:  # 允许 `prototype.codex_api` 与 `codex_api`（server.py 从 prototype 启动）两种导入
    from prototype.adapters.codex_adapter import (  # type: ignore
        CodexAdapter,
        CodexAdapterError,
        CodexSettings,
        sanitize,
    )
except ImportError:  # pragma: no cover - 取决于启动路径
    from adapters.codex_adapter import (  # type: ignore
        CodexAdapter,
        CodexAdapterError,
        CodexSettings,
        sanitize,
    )

ROOT = Path(__file__).resolve().parent
DEFAULT_TITLE = "Codex 会话"
STATUS_TTL = 30.0
SESSIONS_TTL = 15.0
MAX_TEXT = 20000
MAX_TITLE = 80

_EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+")
_SECRET_RE = re.compile(
    r"(?i)(sk-[A-Za-z0-9_\-]{8,}|ark-[A-Za-z0-9_\-]{8,}|Bearer\s+\S+)"
)


def _redact(text: Any) -> str:
    """脱敏邮箱/令牌形态但不折叠空白（保留消息正文与代码格式）。"""
    s = str(text or "")
    s = _SECRET_RE.sub("<redacted>", s)
    s = _EMAIL_RE.sub("<email>", s)
    return s


def _err_text(exc: Any, limit: int = 300) -> str:
    """所有错误统一经 adapter.sanitize 处理（去邮箱/令牌、折叠空白、截断）。"""
    msg = str(exc) if str(exc or "") else type(exc).__name__
    return sanitize(msg, limit) or "Codex 上游错误"


def _now_ms() -> int:
    return int(time.time() * 1000)


def _norm_ts(value: Any) -> int | None:
    """把上游时间戳归一为毫秒整数；无法确认则返回 None，不编造。"""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        iv = int(value)
        if 1_000_000_000 <= iv < 10_000_000_000:  # 秒 -> 毫秒
            return iv * 1000
        return iv
    if isinstance(value, str):
        s = value.strip()
        if not s:
            return None
        if s.isdigit():
            return _norm_ts(int(s))
        try:
            from datetime import datetime

            return int(datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp() * 1000)
        except Exception:
            return None
    return None


def _safe_title(value: Any, default: str = DEFAULT_TITLE) -> str:
    t = sanitize(value, MAX_TITLE) if value is not None else ""
    return t or default


def _title_from_text(text: str) -> str:
    return _safe_title(text, DEFAULT_TITLE)


def _valid_sid(sid: Any) -> bool:
    if not isinstance(sid, str) or not sid or len(sid) > 300:
        return False
    return all(ord(ch) >= 32 and ch != "\x7f" for ch in sid)


def _sse(obj: dict[str, Any]) -> str:
    return "data: " + json.dumps(obj, ensure_ascii=False) + "\n\n"


def _normalize_usage(raw: Any) -> dict[str, Any] | None:
    """把适配器/事件里的真实 token usage 归一为 {input,output,total}。"""
    if not isinstance(raw, dict) or not raw:
        return None
    if isinstance(raw.get("total"), dict):
        raw = raw["total"]

    def _pick(*keys: str) -> int | None:
        for key in keys:
            if key in raw and raw[key] is not None:
                try:
                    return int(raw[key])
                except (TypeError, ValueError):
                    return None
        return None

    inp = _pick("inputTokens", "input_tokens", "input", "prompt_tokens")
    out = _pick("outputTokens", "output_tokens", "output", "completion_tokens")
    total = _pick("totalTokens", "total_tokens", "total")
    if inp is None and out is None and total is None:
        return None
    return {"input": inp, "output": out, "total": total}


def build_router(
    auth_dependency: Any = None,
    emit_event: Any = None,
    adapter_factory: Any = None,
    state_dir: Any = None,
) -> APIRouter:
    """构建 Codex 路由。测试可注入假 adapter / 假 emit_event / 临时 state_dir。"""
    base_state = Path(
        state_dir if state_dir is not None else os.environ.get("NEXUS_STATE_DIR", str(ROOT / ".state"))
    )
    chat_path = base_state / "codex_chats.json"
    factory = adapter_factory or (lambda: CodexAdapter(CodexSettings()))

    transcript_lock = threading.RLock()
    adapter_lock = threading.RLock()
    active_lock = threading.Lock()
    adapter_box: dict[str, Any] = {"adapter": None}
    active_box: dict[str, Any] = {"rec": None}
    status_cache: dict[str, Any] = {"at": 0.0, "data": None}
    sessions_cache: dict[int, dict[str, Any]] = {}

    # ------------------------------------------------------------------
    # transcript 持久化
    # ------------------------------------------------------------------
    def _load_transcript() -> dict[str, Any]:
        try:
            if not chat_path.exists():
                return {"sessions": {}}
            data = json.loads(chat_path.read_text(encoding="utf-8"))
            if isinstance(data, dict) and isinstance(data.get("sessions"), dict):
                return {"sessions": data["sessions"]}
        except Exception:
            pass
        return {"sessions": {}}

    def _save_transcript(data: dict[str, Any]) -> None:
        try:
            base_state.mkdir(parents=True, exist_ok=True)
            try:
                os.chmod(base_state, 0o700)
            except Exception:
                pass
            tmp = base_state / f".codex_chats.{uuid.uuid4().hex[:10]}.tmp"
            payload = json.dumps(data, ensure_ascii=False, indent=1)
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    f.write(payload)
                    f.flush()
                    os.fsync(f.fileno())
                os.chmod(tmp, 0o600)
                os.replace(tmp, chat_path)
                try:
                    os.chmod(chat_path, 0o600)
                except Exception:
                    pass
            except Exception:
                try:
                    tmp.unlink(missing_ok=True)
                except Exception:
                    pass
                raise
        except Exception:
            # 落盘失败不阻断 SSE；本轮响应仍以真实上游结果为准
            pass

    def _get_or_create_entry(data: dict[str, Any], sid: str) -> dict[str, Any]:
        sessions = data.setdefault("sessions", {})
        entry = sessions.get(sid)
        if not isinstance(entry, dict):
            entry = {
                "session": {
                    "id": sid,
                    "title": DEFAULT_TITLE,
                    "created_at": None,
                    "updated_at": None,
                    "live": False,
                },
                "messages": [],
                "activities": [],
            }
            sessions[sid] = entry
        else:
            sess = entry.get("session")
            if not isinstance(sess, dict):
                sess = {
                    "id": sid,
                    "title": DEFAULT_TITLE,
                    "created_at": None,
                    "updated_at": None,
                    "live": False,
                }
                entry["session"] = sess
            else:
                sess.setdefault("id", sid)
                sess.setdefault("title", DEFAULT_TITLE)
                sess.setdefault("created_at", None)
                sess.setdefault("updated_at", None)
                sess.setdefault("live", False)
            if not isinstance(entry.get("messages"), list):
                entry["messages"] = []
            if not isinstance(entry.get("activities"), list):
                entry["activities"] = []
        return entry

    def _session_public(sess: dict[str, Any], sid: str) -> dict[str, Any]:
        raw_title = sess.get("title")
        title = _safe_title(raw_title, DEFAULT_TITLE) if raw_title else DEFAULT_TITLE
        return {
            "id": sid,
            "title": title,
            "created_at": _norm_ts(sess.get("created_at")),
            "updated_at": _norm_ts(sess.get("updated_at")),
            "live": bool(sess.get("live")),
        }

    def _message_public(msg: Any) -> dict[str, Any] | None:
        if not isinstance(msg, dict):
            return None
        out: dict[str, Any] = {
            "id": str(msg.get("id") or ""),
            "role": str(msg.get("role") or "assistant"),
            "content": _redact(msg.get("content") or ""),
            "ts": msg.get("ts"),
        }
        if msg.get("usage") is not None:
            out["usage"] = msg.get("usage")
        if msg.get("model") is not None:
            out["model"] = _redact(msg.get("model"))
        return out

    def _activity_public(act: Any) -> dict[str, Any] | None:
        if not isinstance(act, dict):
            return None
        return {
            "type": str(act.get("type") or "tool"),
            "phase": act.get("phase"),
            "name": sanitize(act.get("name") or "", 120) or "工具",
            "ts": act.get("ts"),
        }

    # ------------------------------------------------------------------
    # adapter 单例 / 生命周期
    # ------------------------------------------------------------------
    def _close_adapter(adapter: Any) -> None:
        if adapter is None:
            return
        close = getattr(adapter, "close", None)
        if callable(close):
            try:
                close()
            except Exception:
                pass

    def _acquire_adapter_locked() -> Any:
        adapter = adapter_box.get("adapter")
        if adapter is None:
            adapter = factory()
            adapter_box["adapter"] = adapter
        return adapter

    def _reset_adapter_locked(expected: Any = None) -> None:
        adapter = adapter_box.get("adapter")
        if expected is not None and adapter is not expected:
            return
        adapter_box["adapter"] = None
        _close_adapter(adapter)

    def _active_rec() -> dict[str, Any] | None:
        with active_lock:
            return active_box.get("rec")

    def _active_sid() -> str | None:
        rec = _active_rec()
        return rec.get("sid") if isinstance(rec, dict) else None

    def _clear_active(rec: dict[str, Any]) -> None:
        with active_lock:
            if active_box.get("rec") is rec:
                active_box["rec"] = None

    # ------------------------------------------------------------------
    # emit_event（可选 async 回调，失败不影响对话）
    # ------------------------------------------------------------------
    async def _emit(etype: str, sid: str, data: dict[str, Any]) -> None:
        if emit_event is None:
            return
        try:
            if inspect.iscoroutinefunction(emit_event):
                await emit_event(etype, "codex", sid, data)
            else:
                res = await asyncio.to_thread(emit_event, etype, "codex", sid, data)
                if inspect.isawaitable(res):
                    await res
        except Exception:
            return

    def _schedule_emit(
        loop: asyncio.AbstractEventLoop | None,
        sid: str,
        etype: str,
        data: dict[str, Any],
        wait: bool = False,
    ) -> None:
        if emit_event is None or loop is None or loop.is_closed():
            return
        try:
            fut = asyncio.run_coroutine_threadsafe(_emit(etype, sid, data), loop)
        except Exception:
            return
        if wait:
            try:
                fut.result(timeout=5.0)
            except Exception:
                pass

    # ------------------------------------------------------------------
    # status
    # ------------------------------------------------------------------
    def _refresh_status_sync() -> dict[str, Any]:
        started = time.monotonic()
        try:
            with adapter_lock:
                adapter = _acquire_adapter_locked()
                try:
                    h = adapter.health()
                except Exception:
                    _reset_adapter_locked(adapter)
                    raise
                if not isinstance(h, dict):
                    h = {}
                online = h.get("status") == "online" or h.get("online") is True
                lat = h.get("latency_ms")
                if not isinstance(lat, (int, float)) or isinstance(lat, bool):
                    lat = int((time.monotonic() - started) * 1000)
                version = h.get("version")
                auth = h.get("auth")
                data = {
                    "online": bool(online),
                    "version": (str(version) if version is not None else None),
                    "auth": (str(auth) if auth is not None else "unknown"),
                    "detail": sanitize(h.get("detail") or "", 300),
                    "latency_ms": int(lat),
                    "source": "SSH codex app-server",
                }
                if not online:
                    _reset_adapter_locked(adapter)
            return data
        except Exception as exc:
            return {
                "online": False,
                "version": None,
                "auth": "unknown",
                "detail": _err_text(exc, 300),
                "latency_ms": int((time.monotonic() - started) * 1000),
                "source": "SSH codex app-server",
            }

    def _get_status_sync() -> dict[str, Any]:
        now = time.monotonic()
        cached = status_cache.get("data")
        if cached is not None and now - float(status_cache.get("at") or 0.0) < STATUS_TTL:
            return dict(cached)
        if cached is not None and _active_sid() is not None:
            # adapter 正被轮次占用，先返回缓存，不在请求里长时间阻塞
            return dict(cached)
        data = _refresh_status_sync()
        status_cache["at"] = time.monotonic()
        status_cache["data"] = data
        return dict(data)

    # ------------------------------------------------------------------
    # sessions
    # ------------------------------------------------------------------
    def _map_session(raw: Any) -> dict[str, Any] | None:
        if not isinstance(raw, dict):
            return None
        sid = raw.get("id")
        if not isinstance(sid, str) or not sid:
            return None
        live = bool(raw.get("live"))
        return {
            "id": sid,
            "title": _safe_title(raw.get("title") if raw.get("title") is not None else raw.get("name")),
            "live": live,
            "created_at": _norm_ts(raw.get("created_at")),
            "updated_at": _norm_ts(raw.get("updated_at")),
        }

    def _refresh_sessions_sync(limit: int) -> dict[str, Any]:
        try:
            with adapter_lock:
                adapter = _acquire_adapter_locked()
                try:
                    raw = adapter.list_sessions(limit)
                except Exception:
                    _reset_adapter_locked(adapter)
                    raise
            out: list[dict[str, Any]] = []
            if isinstance(raw, list):
                for item in raw:
                    mapped = _map_session(item)
                    if mapped is not None:
                        out.append(mapped)
                    if len(out) >= limit:
                        break
            return {"sessions": out}
        except Exception as exc:
            return {"sessions": [], "detail": _err_text(exc, 300)}

    def _get_sessions_sync(limit: int) -> dict[str, Any]:
        limit = max(1, min(int(limit), 100))
        now = time.monotonic()
        cached = sessions_cache.get(limit)
        if cached and now - float(cached.get("at") or 0.0) < SESSIONS_TTL:
            return {"sessions": [dict(s) for s in cached.get("sessions", [])]}
        if cached and _active_sid() is not None:
            return {"sessions": [dict(s) for s in cached.get("sessions", [])]}
        data = _refresh_sessions_sync(limit)
        if "detail" not in data:
            sessions_cache[limit] = {"at": time.monotonic(), "sessions": [dict(s) for s in data["sessions"]]}
        elif cached:
            return {"sessions": [dict(s) for s in cached.get("sessions", [])]}
        return data

    def _lookup_remote_session(sid: str) -> dict[str, Any] | None:
        # 先查已有缓存（不触碰 adapter）
        for cached in list(sessions_cache.values()):
            for item in cached.get("sessions", []):
                if isinstance(item, dict) and item.get("id") == sid:
                    return dict(item)
        if _active_sid() is not None:
            return None
        data = _get_sessions_sync(100)
        for item in data.get("sessions", []):
            if isinstance(item, dict) and item.get("id") == sid:
                return dict(item)
        return None

    # ------------------------------------------------------------------
    # transcript 读取 / 轮次写入
    # ------------------------------------------------------------------
    def _messages_view_sync(sid: str) -> dict[str, Any]:
        with transcript_lock:
            data = _load_transcript()
            entry = data["sessions"].get(sid)
            if isinstance(entry, dict):
                sess_raw = entry.get("session") if isinstance(entry.get("session"), dict) else {}
                session = _session_public(sess_raw, sid)
                messages = [
                    m
                    for m in (_message_public(x) for x in entry.get("messages") or [])
                    if m is not None
                ]
                activities = [
                    a
                    for a in (_activity_public(x) for x in entry.get("activities") or [])
                    if a is not None
                ]
                if _active_sid() == sid:
                    session["live"] = True
                return {"session": session, "messages": messages, "activities": activities}
        remote = None
        try:
            remote = _lookup_remote_session(sid)
        except Exception:
            remote = None
        if remote:
            session = {
                "id": sid,
                "title": _safe_title(remote.get("title")),
                "created_at": remote.get("created_at"),
                "updated_at": remote.get("updated_at"),
                "live": bool(remote.get("live")) or _active_sid() == sid,
            }
        else:
            session = {
                "id": sid,
                "title": DEFAULT_TITLE,
                "created_at": None,
                "updated_at": None,
                "live": _active_sid() == sid,
            }
        return {"session": session, "messages": [], "activities": []}

    def _begin_turn_sync(rec: dict[str, Any]) -> str:
        sid = rec["sid"]
        text = rec["text"]
        now = _now_ms()
        user_msg = {
            "id": uuid.uuid4().hex,
            "role": "user",
            "content": _redact(text),
            "ts": now,
        }
        with transcript_lock:
            data = _load_transcript()
            entry = _get_or_create_entry(data, sid)
            sess = entry["session"]
            if sess.get("created_at") is None:
                sess["created_at"] = now
            sess["updated_at"] = now
            sess["live"] = True
            cur_title = sess.get("title")
            if (not cur_title or cur_title == DEFAULT_TITLE) and not entry.get("messages"):
                sess["title"] = _title_from_text(text)
            entry["messages"].append(user_msg)
            _save_transcript(data)
            title = _safe_title(sess.get("title"), DEFAULT_TITLE)
        with rec["lock"]:
            rec["user_msg"] = user_msg
            rec["title"] = title
        return title

    def _finalize_turn_sync(
        rec: dict[str, Any], result: Any, error: Any
    ) -> dict[str, Any]:
        sid = rec["sid"]
        now = _now_ms()
        with rec["lock"]:
            activities = list(rec.get("activities") or [])
            last_error = rec.get("last_error")
            stop_requested = bool(rec.get("stop_requested"))
        ok = error is None and isinstance(result, dict)
        status = result.get("status") if isinstance(result, dict) else None
        if ok and status not in (None, "completed"):
            ok = False
            error = CodexAdapterError(
                f"Codex 轮次未成功：{sanitize(last_error or status or 'unknown', 240)}"
            )
        if ok:
            text_out = _redact(result.get("text") if isinstance(result.get("text"), str) else "")
            usage = _normalize_usage(result.get("usage"))
            msg: dict[str, Any] = {
                "id": uuid.uuid4().hex,
                "role": "assistant",
                "content": text_out,
                "ts": now,
            }
            if usage is not None:
                msg["usage"] = usage
            with transcript_lock:
                data = _load_transcript()
                entry = _get_or_create_entry(data, sid)
                sess = entry["session"]
                sess["updated_at"] = now
                sess["live"] = True
                entry["messages"].append(msg)
                entry["activities"].extend(activities)
                _save_transcript(data)
                title = _safe_title(sess.get("title") or rec.get("title"), DEFAULT_TITLE)
            return {
                "ok": True,
                "message": msg,
                "usage": usage,
                "text": text_out,
                "title": title,
                "terminal_event": result.get("terminal_event"),
            }
        if error is None:
            error = CodexAdapterError("Codex 未返回有效结果")
        err_text = _err_text(error, 300)
        with transcript_lock:
            data = _load_transcript()
            entry = _get_or_create_entry(data, sid)
            sess = entry["session"]
            sess["updated_at"] = now
            entry["activities"].extend(activities)
            _save_transcript(data)
            title = _safe_title(sess.get("title") or rec.get("title"), DEFAULT_TITLE)
        return {
            "ok": False,
            "error": err_text,
            "title": title,
            "stop_requested": stop_requested,
        }

    # ------------------------------------------------------------------
    # SSE 轮次线程
    # ------------------------------------------------------------------
    def _push_q(loop: asyncio.AbstractEventLoop, q: asyncio.Queue, item: Any) -> None:
        try:
            if not loop.is_closed():
                loop.call_soon_threadsafe(q.put_nowait, item)
        except Exception:
            pass

    def _safe_stop_thread(adapter: Any, sid: str) -> None:
        try:
            adapter.stop(sid)
        except Exception:
            pass

    def _start_turn_worker(
        rec: dict[str, Any], loop: asyncio.AbstractEventLoop, q: asyncio.Queue
    ) -> threading.Thread:
        sid = rec["sid"]
        text = rec["text"]

        def on_adapter_event(ev: Any) -> None:
            # 适配器同步回调在本线程内直接调用；任何异常都不能打断上游轮次
            try:
                if not isinstance(ev, dict):
                    return
                typ = ev.get("type")
                if typ == "delta":
                    delta = ev.get("text")
                    if isinstance(delta, str) and delta:
                        _push_q(loop, q, ("event", {"type": "delta", "text": delta}))
                elif typ == "tool":
                    phase = str(ev.get("phase") or "started")
                    name = sanitize(ev.get("name") or "工具", 120) or "工具"
                    act = {"type": "tool", "phase": phase, "name": name, "ts": _now_ms()}
                    with rec["lock"]:
                        rec["activities"].append(act)
                    _push_q(loop, q, ("event", {"type": "tool", "phase": phase, "name": name}))
                    _schedule_emit(
                        loop,
                        sid,
                        "task.tool",
                        {"phase": phase, "name": name},
                        wait=False,
                    )
                elif typ == "error":
                    msg = sanitize(ev.get("message") or "codex error", 300) or "Codex 执行出错"
                    with rec["lock"]:
                        rec["last_error"] = msg
                    _push_q(loop, q, ("event", {"type": "error", "message": msg}))
                elif typ == "status":
                    stage = sanitize(ev.get("stage") or "", 120)
                    if stage:
                        _push_q(loop, q, ("event", {"type": "status", "stage": stage}))
                elif typ == "done":
                    # 适配器的 done 不含 usage/message；统一等 send_message 返回后发真实 done
                    return
                elif typ == "usage":
                    with rec["lock"]:
                        rec["usage_event"] = ev.get("usage")
                else:
                    return
            except Exception:
                return

        def worker() -> None:
            result: Any = None
            error: Any = None
            try:
                with adapter_lock:
                    adapter = _acquire_adapter_locked()
                    with rec["lock"]:
                        rec["adapter"] = adapter
                    try:
                        result = adapter.send_message(
                            sid,
                            text,
                            emit=on_adapter_event,
                        )
                    except Exception as exc:
                        error = exc
                        _reset_adapter_locked(adapter)
            except Exception as exc:
                error = exc
            # 若适配器未返回 usage 但事件里给了真实 usage，则采用事件里的值
            if isinstance(result, dict) and result.get("usage") is None:
                with rec["lock"]:
                    ev_usage = rec.get("usage_event")
                if ev_usage is not None:
                    result = dict(result)
                    result["usage"] = ev_usage
            try:
                outcome = _finalize_turn_sync(rec, result, error)
            except Exception as exc:
                # 即使 transcript 处理异常也必须清理 active 并给出真实失败
                outcome = {
                    "ok": False,
                    "error": _err_text(exc, 300),
                    "title": _safe_title(rec.get("title"), DEFAULT_TITLE),
                    "stop_requested": False,
                }
            if outcome["ok"]:
                terminal_ev = outcome.get("terminal_event") or "turn/completed"
                _schedule_emit(
                    loop,
                    sid,
                    "task.deliverable",
                    {"name": "回复", "text": outcome["text"][:4000], "source": "codex_api"},
                    wait=True,
                )
                _schedule_emit(
                    loop,
                    sid,
                    "task.completed",
                    {
                        "title": outcome["title"],
                        "stage": "已完成",
                        "evidence": f"codex:{terminal_ev}",
                        "source": "codex_api",
                        "usage": outcome.get("usage"),
                        "tokens": (outcome.get("usage") or {}).get("total") if isinstance(outcome.get("usage"), dict) else None,
                    },
                    wait=True,
                )
            elif outcome.get("stop_requested"):
                _schedule_emit(
                    loop,
                    sid,
                    "task.cancelled",
                    {"reason": "user_requested_stop", "source": "codex_api"},
                    wait=True,
                )
            else:
                _schedule_emit(
                    loop,
                    sid,
                    "task.failed",
                    {
                        "title": outcome["title"],
                        "reason": outcome["error"],
                        "evidence": "codex_api",
                        "source": "codex_api",
                    },
                    wait=True,
                )
            with rec["lock"]:
                rec["finished"] = True
            _clear_active(rec)
            if outcome["ok"]:
                _push_q(
                    loop,
                    q,
                    (
                        "result",
                        {
                            "message": outcome["message"],
                            "usage": outcome["usage"],
                            "text": outcome["text"],
                        },
                    ),
                )
            else:
                _push_q(loop, q, ("error", outcome["error"]))

        thread = threading.Thread(target=worker, name=f"nexus-codex-turn-{sid[:8]}", daemon=True)
        with rec["lock"]:
            rec["thread"] = thread
            rec["worker_started"] = True
        try:
            thread.start()
        except Exception:
            with rec["lock"]:
                rec["worker_started"] = False
            _clear_active(rec)
            raise
        return thread

    # ------------------------------------------------------------------
    # 路由
    # ------------------------------------------------------------------
    dependencies = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter(tags=["codex"], dependencies=dependencies)

    async def _read_json(request: Request) -> dict[str, Any]:
        try:
            body = await request.json()
        except Exception:
            return {}
        return body if isinstance(body, dict) else {}

    @router.get("/api/codex/status")
    async def codex_status() -> dict[str, Any]:
        return await asyncio.to_thread(_get_status_sync)

    @router.get("/api/codex/sessions")
    async def codex_sessions(limit: int = 20) -> dict[str, Any]:
        try:
            lim = max(1, min(int(limit), 100))
        except Exception:
            lim = 20
        return await asyncio.to_thread(_get_sessions_sync, lim)

    @router.post("/api/codex/sessions")
    async def codex_create_session(request: Request) -> Any:
        body = await _read_json(request)
        raw_title = body.get("title")
        title: str | None = None
        if isinstance(raw_title, str) and raw_title.strip():
            title = _safe_title(raw_title.strip(), DEFAULT_TITLE)

        def _create() -> dict[str, Any]:
            with adapter_lock:
                adapter = _acquire_adapter_locked()
                try:
                    res = adapter.create_session(title)
                except Exception:
                    _reset_adapter_locked(adapter)
                    raise
            if not isinstance(res, dict) or not res.get("id"):
                raise CodexAdapterError("thread/start 未返回会话 id")
            sid = str(res["id"])
            if not _valid_sid(sid):
                raise CodexAdapterError("thread/start 返回了非法会话 id")
            now = _now_ms()
            sess_title = _safe_title(res.get("title") or title, DEFAULT_TITLE)
            session = {
                "id": sid,
                "title": sess_title,
                "created_at": now,
                "updated_at": now,
                "live": True,
            }
            with transcript_lock:
                data = _load_transcript()
                entry = _get_or_create_entry(data, sid)
                entry["session"] = session
                _save_transcript(data)
            sessions_cache.clear()
            return session

        try:
            session = await asyncio.to_thread(_create)
            return {"session": session}
        except Exception as exc:
            detail = _err_text(exc, 300)
            status = 400 if "未返回" in detail or "非法" in detail else 502
            return JSONResponse({"error": "create_failed", "detail": detail}, status_code=status)

    @router.get("/api/codex/sessions/{sid}/messages")
    async def codex_messages(sid: str) -> Any:
        if not _valid_sid(sid):
            return JSONResponse({"error": "invalid_sid", "detail": "会话标识不合法"}, status_code=400)
        try:
            data = await asyncio.to_thread(_messages_view_sync, sid)
            return data
        except Exception as exc:
            # 读取 transcript 不应因上游/文件异常返回 500
            return {
                "session": {
                    "id": sid,
                    "title": DEFAULT_TITLE,
                    "created_at": None,
                    "updated_at": None,
                    "live": False,
                },
                "messages": [],
                "activities": [],
                "detail": _err_text(exc, 300),
            }

    @router.post("/api/codex/sessions/{sid}/messages")
    async def codex_send_message(sid: str, request: Request) -> Any:
        if not _valid_sid(sid):
            return JSONResponse({"error": "invalid_sid", "detail": "会话标识不合法"}, status_code=400)
        body = await _read_json(request)
        text = body.get("text")
        if not isinstance(text, str) or not text.strip():
            return JSONResponse({"error": "empty", "detail": "消息不能为空"}, status_code=400)
        if len(text) > MAX_TEXT:
            return JSONResponse({"error": "too_long", "detail": "消息超过 2 万字上限"}, status_code=413)

        loop = asyncio.get_running_loop()
        q: asyncio.Queue = asyncio.Queue()
        rec: dict[str, Any] = {
            "sid": sid,
            "text": text,
            "loop": loop,
            "queue": q,
            "adapter": None,
            "thread": None,
            "worker_started": False,
            "finished": False,
            "stop_requested": False,
            "activities": [],
            "last_error": None,
            "usage_event": None,
            "title": None,
            "lock": threading.Lock(),
        }
        with active_lock:
            if active_box.get("rec") is not None:
                return JSONResponse({"error": "busy"}, status_code=409)
            active_box["rec"] = rec

        async def gen():
            error_sent = False
            try:
                yield _sse({"type": "status", "stage": "正在连接 Codex", "source": "codex_api"})
                title = await asyncio.to_thread(_begin_turn_sync, rec)
                await _emit(
                    "task.created",
                    sid,
                    {
                        "title": title,
                        "goal": _redact(text)[:500],
                        "agent": "codex",
                        "device": "codex-host",
                        "stage": "运行中",
                        "source": "codex_api",
                    },
                )
                await _emit(
                    "task.stage",
                    sid,
                    {"stage": "Codex 正在思考", "source": "codex_api"},
                )
                _start_turn_worker(rec, loop, q)
                while True:
                    kind, payload = await q.get()
                    if kind == "event":
                        ev = payload if isinstance(payload, dict) else {}
                        typ = ev.get("type")
                        if typ == "delta":
                            delta = _redact(ev.get("text") or "")
                            if delta:
                                yield _sse({"type": "delta", "text": delta})
                        elif typ == "tool":
                            phase = str(ev.get("phase") or "started")
                            name = sanitize(ev.get("name") or "工具", 120) or "工具"
                            yield _sse({"type": "tool", "phase": phase, "name": name})
                        elif typ == "error":
                            msg = sanitize(ev.get("message") or "Codex 执行出错", 300) or "Codex 执行出错"
                            error_sent = True
                            yield _sse({"type": "error", "message": msg})
                        elif typ == "status":
                            stage = sanitize(ev.get("stage") or "", 120)
                            if stage:
                                yield _sse({"type": "status", "stage": stage})
                    elif kind == "result":
                        outcome = payload if isinstance(payload, dict) else {}
                        yield _sse(
                            {
                                "type": "done",
                                "message": outcome.get("message"),
                                "usage": outcome.get("usage"),
                                "text": outcome.get("text") or "",
                                "session_id": sid,
                            }
                        )
                        break
                    elif kind == "error":
                        if not error_sent:
                            yield _sse(
                                {
                                    "type": "error",
                                    "message": sanitize(
                                        payload or "Codex 执行出错", 300
                                    )
                                    or "Codex 执行出错",
                                }
                            )
                        break
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                # 处理器自身异常：清洗后以 SSE error 结束，并尝试停止上游
                with rec["lock"]:
                    rec["stop_requested"] = True
                try:
                    yield _sse({"type": "error", "message": _err_text(exc, 300)})
                except Exception:
                    pass
            finally:
                with rec["lock"]:
                    started = bool(rec.get("worker_started"))
                    finished = bool(rec.get("finished"))
                    thread = rec.get("thread")
                    adapter = rec.get("adapter")
                if not started:
                    _clear_active(rec)
                elif not finished:
                    # 流提前结束/断连：标记停止并请求中断，由 worker 收尾清理 transcript 与 active
                    with rec["lock"]:
                        rec["stop_requested"] = True
                    if adapter is not None:
                        threading.Thread(
                            target=_safe_stop_thread,
                            args=(adapter, sid),
                            daemon=True,
                        ).start()

        return StreamingResponse(
            gen(),
            media_type="text/event-stream",
            headers={
                "Cache-Control": "no-cache, no-transform",
                "X-Accel-Buffering": "no",
                "Connection": "keep-alive",
            },
        )

    @router.post("/api/codex/sessions/{sid}/stop")
    async def codex_stop(sid: str) -> Any:
        if not _valid_sid(sid):
            return JSONResponse({"error": "invalid_sid", "detail": "会话标识不合法"}, status_code=400)
        rec = _active_rec()
        if rec is None or rec.get("sid") != sid:
            return JSONResponse(
                {"ok": False, "error": "no_active_turn", "detail": "该会话没有进行中的轮次"},
                status_code=409,
            )
        with rec["lock"]:
            adapter = rec.get("adapter")
            rec["stop_requested"] = True
        if adapter is None:
            for _ in range(20):
                await asyncio.sleep(0.05)
                with rec["lock"]:
                    adapter = rec.get("adapter")
                    if bool(rec.get("finished")):
                        break
                if adapter is not None:
                    break
        if adapter is None:
            with rec["lock"]:
                if not rec.get("finished"):
                    rec["stop_requested"] = False
            return JSONResponse(
                {"ok": False, "error": "turn_not_ready", "detail": "轮次尚未开始"},
                status_code=409,
            )
        try:
            res = await asyncio.to_thread(adapter.stop, sid)
        except Exception as exc:
            with rec["lock"]:
                if not rec.get("finished"):
                    rec["stop_requested"] = False
            return JSONResponse(
                {"ok": False, "error": "stop_failed", "detail": _err_text(exc, 300)},
                status_code=502,
            )
        if isinstance(res, dict) and res.get("ok") is False:
            with rec["lock"]:
                if not rec.get("finished"):
                    rec["stop_requested"] = False
            detail = sanitize(res.get("detail") or "中断失败", 300) or "中断失败"
            return JSONResponse(
                {"ok": False, "error": "stop_failed", "detail": detail},
                status_code=409,
            )
        return {"ok": True}

    return router


__all__ = ["build_router"]
