#!/usr/bin/env python3
"""Zero（天枢掌上终端）taskd -> Nexus 统一事件总线适配器（v0.3.1）。

真实数据源（2026-12-24 实测）：
- 生产 taskd 运行在云服务器：systemd `tianshu-taskd`，socket `/run/tianshu-task.sock`，
  SQLite `/var/lib/tianshu/tasks.db`（tasks / task_events / approvals / control_requests）。
- Nexus 容器内可直接访问只读 Unix socket `/opt/data/tianshu-task.sock`（JSON-lines RPC：
  ping / list_tasks / events / stats），无需凭据；也支持只读 SQLite 文件作为回退。
- 本模块不修改 server.py；写入 events.db 时使用与 `_insert_event_sync` 完全兼容的
  `task_events(seq, ts, type, agent, task_id, data)` 表结构，并额外维护适配器自己的
  去重/游标表 `zero_bus_seen` / `zero_bus_state`（不改变主表结构）。

集成方式（由主会话完成）：
    from fastapi import Depends
    from adapters.zero_bus import default_service, make_router, run_sync_loop

    # 可选：把新事件实时推给现有 SSE 订阅者
    # def notify(ev): ...
    # default_service.event_sink = notify

    app.include_router(make_router(default_service, auth_dependency=require_auth))
    # lifespan 中：sync_task = asyncio.create_task(run_sync_loop(default_service, 15))

CLI：
    python3 prototype/adapters/zero_bus.py status
    python3 prototype/adapters/zero_bus.py sync --db /tmp/zero_events.db --full
    python3 prototype/adapters/zero_bus.py replay --after 0 --limit 50
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import socket
import sqlite3
import sys
import time
from pathlib import Path
from typing import Any, Callable

try:
    from fastapi import APIRouter, Depends, HTTPException, Query
    from fastapi.responses import JSONResponse
except Exception:  # pragma: no cover - FastAPI 是运行依赖，缺失时仅禁用路由
    APIRouter = None  # type: ignore[assignment]
    Depends = None  # type: ignore[assignment]
    HTTPException = None  # type: ignore[assignment]
    Query = None  # type: ignore[assignment]
    JSONResponse = None  # type: ignore[assignment]

# ---------------------------------------------------------------------------
# 常量与默认配置（全部可用环境变量覆盖，不写死凭据）
# ---------------------------------------------------------------------------
PROTOTYPE_DIR = Path(__file__).resolve().parent.parent
STATE_DIR = Path(os.environ.get("NEXUS_STATE_DIR", str(PROTOTYPE_DIR / ".state")))
DEFAULT_EVENTS_DB = Path(os.environ.get("NEXUS_EVENTS_DB", str(STATE_DIR / "events.db")))
DEFAULT_TASKD_SOCKET = Path(
    os.environ.get("NEXUS_ZERO_TASKD_SOCKET", "/opt/data/tianshu-task.sock")
)
DEFAULT_TASKD_DB = Path(
    os.environ.get("NEXUS_ZERO_TASKD_DB", "/var/lib/tianshu/tasks.db")
)
DEFAULT_SOURCE_KEY = os.environ.get("NEXUS_ZERO_SOURCE_KEY", "zero-taskd")
DEFAULT_SYNC_INTERVAL = float(os.environ.get("NEXUS_ZERO_SYNC_INTERVAL", "15"))
EVENT_BATCH = 500
MAX_DELIVERABLE_CHARS = 4000
AGENT = "zero"
SOURCE_LABEL = "zero.taskd"

# 与 prototype/server.py 的 _probe_zero / taskd.py 一致的运行态集合
RUNNING_STATES = {"queued", "running", "waiting_approval", "stopping", "cancel_pending"}
TERMINAL_STATES = {"done", "failed", "cancelled", "interrupted", "cancel_failed"}

STATE_TO_STATUS = {
    "queued": "queued",
    "running": "running",
    "waiting_approval": "waiting_approval",
    "stopping": "stopping",
    "cancel_pending": "stopping",
    "done": "completed",
    "failed": "failed",
    "cancelled": "cancelled",
    "interrupted": "interrupted",
    "cancel_failed": "failed",
}
STATE_TO_STAGE = {
    "queued": "排队中",
    "running": "执行中",
    "waiting_approval": "等待确认",
    "stopping": "取消中",
    "cancel_pending": "取消待确认",
    "done": "已完成",
    "failed": "失败",
    "cancelled": "已取消",
    "interrupted": "已中断",
    "cancel_failed": "取消失败",
}


class ZeroSourceError(RuntimeError):
    """Zero taskd 数据源不可达或返回错误。"""


class ZeroTaskNotFound(ZeroSourceError):
    """指定 task_id 不存在。"""


# ---------------------------------------------------------------------------
# 时间 / 数据工具
# ---------------------------------------------------------------------------
def now_ms() -> int:
    return int(time.time() * 1000)


def _ts_ms(value: Any) -> int:
    """把 taskd 的秒级 float 时间戳归一为 Nexus 毫秒整数。"""
    if value is None:
        return now_ms()
    try:
        v = float(value)
    except (TypeError, ValueError):
        return now_ms()
    if v <= 0:
        return now_ms()
    # 已是毫秒（> 1e11）则原样取整，否则按秒转毫秒
    return int(v) if v >= 100_000_000_000 else int(round(v * 1000))


def _safe_int(value: Any, default: int = 0) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def _compact_text(text: Any, limit: int) -> tuple[str, int, bool]:
    raw = "" if text is None else str(text)
    return raw[:limit], len(raw), len(raw) > limit


def _base_data(
    event: dict[str, Any],
    task: dict[str, Any] | None,
    payload: dict[str, Any],
    etype: str,
    tid: str,
    ts: int,
) -> dict[str, Any]:
    data: dict[str, Any] = {
        "source": SOURCE_LABEL,
        "zero_type": etype,
        "zero_seq": _safe_int(event.get("seq")),
        "zero_task_id": tid,
        "zero_created_at": ts,
    }
    if task:
        for key in (
            "origin",
            "level",
            "conversation_session_id",
            "device_id",
            "hermes_run_id",
            "attempt",
        ):
            val = task.get(key)
            if val not in (None, ""):
                data[key] = val
    if payload:
        for key in (
            "origin",
            "level",
            "conversation_session_id",
            "device_id",
            "session_id",
            "utterance_id",
        ):
            val = payload.get(key)
            if val not in (None, ""):
                data[key] = val
    return data


# ---------------------------------------------------------------------------
# 归一化：taskd task / event -> Nexus 统一任务 / 事件
# ---------------------------------------------------------------------------
def normalize_task(task: dict[str, Any]) -> dict[str, Any]:
    """把 taskd tasks 表/接口的一行归一为 Nexus 任务视图对象。"""
    state = str(task.get("state") or "queued")
    status = STATE_TO_STATUS.get(state, state)
    stage = STATE_TO_STAGE.get(state, state)
    title = str(task.get("title") or "")
    result = "" if task.get("result_text") is None else str(task.get("result_text"))
    prompt = "" if task.get("prompt") is None else str(task.get("prompt"))
    result_preview = result[:500]
    prompt_preview = prompt[:160]
    created_at = _ts_ms(task.get("created_at"))
    updated_at = _ts_ms(task.get("updated_at"))
    heartbeat_at = task.get("heartbeat_at")
    level = str(task.get("level") or "C")
    origin = str(task.get("origin") or "voice")
    return {
        "id": str(task.get("id") or ""),
        "agent": AGENT,
        "kind": "task",
        "title": title,
        "state": state,
        "status": status,
        "stage": stage,
        "progress": task.get("progress"),
        "level": level,
        "origin": origin,
        "created_at": created_at,
        "started_at": created_at,
        "updated_at": updated_at,
        "heartbeat_at": _ts_ms(heartbeat_at) if heartbeat_at else None,
        "tool_count": None,
        "detail": f"Zero 后台任务 · {stage} · 等级 {level} · 来源 {origin}",
        "can_stop": False,
        "result_preview": result_preview,
        "result_length": len(result),
        "has_result": bool(result),
        "error": task.get("error"),
        "conversation_session_id": task.get("conversation_session_id"),
        "device_id": task.get("device_id"),
        "run_id": task.get("hermes_run_id"),
        "attempt": _safe_int(task.get("attempt"), 1),
        "cancel_requested": bool(task.get("cancel_requested")),
        "delivered": bool(task.get("delivered")),
        "speak_pending": bool(task.get("speak_pending")),
        "prompt_preview": prompt_preview,
        "prompt_length": len(prompt),
    }


def normalize_event(
    event: dict[str, Any], task: dict[str, Any] | None = None
) -> list[dict[str, Any]]:
    """把一条 taskd 事件归一成 1..N 条 Nexus 统一事件。

    返回元素结构：{ts, type, agent, task_id, data, part}。
    `part` 仅用于适配器去重（同一 taskd seq 的 completed 事件可能拆成 deliverable + completed）。
    """
    etype = str(event.get("type") or "")
    payload = event.get("payload")
    if not isinstance(payload, dict):
        payload = {}
    tid = str(event.get("task_id") or payload.get("task_id") or (task or {}).get("id") or "")
    ts = _ts_ms(event.get("created_at"))
    base = _base_data(event, task, payload, etype, tid, ts)
    title = str(payload.get("title") or (task or {}).get("title") or "")
    state_raw = str(payload.get("state") or (task or {}).get("state") or "")
    status = STATE_TO_STATUS.get(state_raw, state_raw or "running")

    def make(etype_out: str, data: dict[str, Any], part: str = "event") -> dict[str, Any]:
        return {
            "ts": ts,
            "type": etype_out,
            "agent": AGENT,
            "task_id": tid,
            "data": data,
            "part": part,
        }

    if etype == "task.created":
        level = str(payload.get("level") or (task or {}).get("level") or "C")
        origin = str(payload.get("origin") or (task or {}).get("origin") or "voice")
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "排队中",
                "status": STATE_TO_STATUS.get(state_raw or "queued", state_raw or "queued"),
                "detail": f"Zero 后台任务 · 等级 {level} · 来源 {origin}",
                "started_at": ts,
                "updated_at": ts,
                "level": level,
                "origin": origin,
            }
        )
        if payload.get("utterance_id"):
            data["utterance_id"] = payload.get("utterance_id")
        return [make("task.created", data)]

    if etype == "task.started":
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "执行中",
                "previous_stage": "排队中",
                "status": "running",
                "progress": "running",
            }
        )
        run_id = payload.get("run_id") or (task or {}).get("hermes_run_id")
        if run_id:
            data["run_id"] = run_id
        return [make("task.stage", data)]

    if etype == "task.progress":
        progress = str(payload.get("progress") or "")
        stage = {"queued": "排队中", "running": "执行中"}.get(progress, progress or "执行中")
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": stage,
                "progress": progress,
                "status": "running",
            }
        )
        return [make("task.stage", data)]

    if etype == "task.needs_approval":
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "等待确认",
                "status": "waiting_approval",
                "prompt_id": payload.get("prompt_id")
                or payload.get("request_id")
                or payload.get("id"),
            }
        )
        return [make("task.stage", data)]

    if etype == "task.approval_resolved":
        decision = payload.get("decision")
        approval_state = payload.get("approval_state")
        approved = approval_state == "approved" or decision in ("approve", "once", "yes", "确认")
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "确认完成" if approved else "已拒绝",
                "status": STATE_TO_STATUS.get(
                    state_raw, state_raw or ("running" if approved else "failed")
                ),
                "decision": decision,
                "approval_state": approval_state,
                "prompt_id": payload.get("prompt_id"),
            }
        )
        return [make("task.stage", data)]

    if etype == "task.steer_requested":
        text, _length, _truncated = _compact_text(payload.get("text"), 500)
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "收到追加指令",
                "status": "running",
                "text": text,
                "request_id": payload.get("request_id"),
            }
        )
        return [make("task.stage", data)]

    if etype in ("task.cancel_requested", "task.stopping", "task.cancel_pending"):
        stage = {
            "task.cancel_requested": "已请求取消",
            "task.stopping": "取消中",
            "task.cancel_pending": "取消待确认",
        }[etype]
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": stage,
                "status": STATE_TO_STATUS.get(state_raw, state_raw or "stopping"),
            }
        )
        if "cancel_requested" in payload:
            data["cancel_requested"] = bool(payload.get("cancel_requested"))
        return [make("task.stage", data)]

    if etype == "task.completed":
        result_text = "" if payload.get("result_text") is None else str(payload.get("result_text"))
        text, text_length, truncated = _compact_text(result_text, MAX_DELIVERABLE_CHARS)
        out: list[dict[str, Any]] = []
        if result_text:
            deliverable = dict(base)
            deliverable.update(
                {
                    "title": title,
                    "name": "回复",
                    "text": text,
                    "text_length": text_length,
                    "truncated": truncated,
                    "stage": "已完成",
                    "status": "completed",
                    "state": "done",
                }
            )
            out.append(make("task.deliverable", deliverable, part="deliverable"))
        completed = dict(base)
        completed.update(
            {
                "title": title,
                "stage": "已完成",
                "status": "completed",
                "evidence": "Zero taskd task.completed",
                "result_length": text_length,
                "has_result": bool(result_text),
            }
        )
        run_id = (task or {}).get("hermes_run_id")
        if run_id:
            completed["run_id"] = run_id
        out.append(make("task.completed", completed, part="completed"))
        return out

    if etype == "task.failed":
        error = payload.get("error")
        reason = str(error or payload.get("reason") or "taskd failed")
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "失败",
                "status": "failed",
                "reason": reason,
                "error": error,
                "evidence": "Zero taskd task.failed",
            }
        )
        return [make("task.failed", data)]

    if etype == "task.cancelled":
        error = payload.get("error")
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "已取消",
                "status": "cancelled",
                "reason": str(error or "cancelled"),
                "evidence": "Zero taskd task.cancelled",
            }
        )
        return [make("task.cancelled", data)]

    if etype == "task.interrupted":
        error = payload.get("error")
        data = dict(base)
        data.update(
            {
                "title": title,
                "stage": "已中断",
                "status": "interrupted",
                "reason": str(error or "interrupted"),
                "evidence": "Zero taskd task.interrupted",
            }
        )
        return [make("task.failed", data)]

    # 未知类型不丢：降级为 task.stage 并保留原始 payload（截断，避免超大事件）
    compact_payload: dict[str, Any] = {}
    for key, value in payload.items():
        if isinstance(value, str):
            compact_payload[key] = value[:500]
        elif isinstance(value, (int, float, bool)) or value is None:
            compact_payload[key] = value
        else:
            compact_payload[key] = str(value)[:500]
    data = dict(base)
    data.update(
        {
            "title": title,
            "stage": etype or "taskd_event",
            "status": status,
            "unmapped": True,
            "zero_payload": compact_payload,
        }
    )
    return [make("task.stage", data)]


# ---------------------------------------------------------------------------
# 数据源：Unix socket RPC / 只读 SQLite / 离线夹具
# ---------------------------------------------------------------------------
class TaskdSocketSource:
    """通过 taskd 的 Unix socket JSON-lines RPC 只读读取任务/事件。"""

    transport = "taskd_socket"

    def __init__(
        self,
        socket_path: str | Path = DEFAULT_TASKD_SOCKET,
        timeout: float = 5.0,
        source_key: str = DEFAULT_SOURCE_KEY,
    ):
        self.socket_path = str(socket_path)
        self.timeout = float(timeout)
        self.source_key = source_key

    def describe(self) -> dict[str, Any]:
        return {
            "transport": self.transport,
            "path": self.socket_path,
            "present": Path(self.socket_path).exists(),
        }

    def _call(self, op: str, **kwargs: Any) -> dict[str, Any]:
        request = {"op": op}
        request.update(kwargs)
        raw = json.dumps(request, ensure_ascii=False).encode("utf-8") + b"\n"
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        try:
            sock.connect(self.socket_path)
            sock.sendall(raw)
            chunks: list[bytes] = []
            while True:
                data = sock.recv(65536)
                if not data:
                    break
                chunks.append(data)
                if b"\n" in data:
                    break
            line = b"".join(chunks).split(b"\n", 1)[0]
            if not line:
                raise ZeroSourceError("empty response from taskd")
            response = json.loads(line.decode("utf-8", "replace"))
        except ZeroSourceError:
            raise
        except Exception as exc:  # noqa: BLE001
            raise ZeroSourceError(
                f"taskd socket {self.socket_path}: {type(exc).__name__}: {exc}"
            ) from exc
        finally:
            try:
                sock.close()
            except Exception:
                pass
        if not response.get("ok"):
            raise ZeroSourceError(
                str(response.get("error") or "taskd error")
                + (f": {response.get('detail')}" if response.get("detail") else "")
            )
        return response

    def ping(self) -> dict[str, Any]:
        return self._call("ping")

    def fetch_tasks(self, limit: int = 1000) -> list[dict[str, Any]]:
        response = self._call("list_tasks", limit=int(limit))
        return list(response.get("tasks") or [])

    def fetch_events(
        self,
        after_seq: int = 0,
        limit: int = EVENT_BATCH,
        task_id: str | None = None,
    ) -> list[dict[str, Any]]:
        kwargs: dict[str, Any] = {"after_seq": int(after_seq), "limit": int(limit)}
        if task_id:
            kwargs["task_id"] = task_id
        response = self._call("events", **kwargs)
        return list(response.get("events") or [])

    def stats(self) -> dict[str, Any]:
        response = self._call("stats")
        return dict(response.get("stats") or {})

    def probe(self) -> dict[str, Any]:
        info = dict(self.describe())
        try:
            pong = self.ping()
            info.update(
                {
                    "online": True,
                    "pong": bool(pong.get("pong")),
                    "stats": self.stats(),
                }
            )
        except Exception as exc:  # noqa: BLE001
            info.update({"online": False, "error": f"{type(exc).__name__}: {exc}"})
        return info


class SqliteZeroSource:
    """以只读方式直接读取 taskd SQLite（真实文件或离线夹具）。"""

    transport = "sqlite"

    def __init__(
        self,
        db_path: str | Path = DEFAULT_TASKD_DB,
        timeout: float = 3.0,
        source_key: str = DEFAULT_SOURCE_KEY,
    ):
        self.db_path = str(db_path)
        self.timeout = float(timeout)
        self.source_key = source_key

    def describe(self) -> dict[str, Any]:
        return {
            "transport": self.transport,
            "path": self.db_path,
            "present": Path(self.db_path).exists(),
        }

    def _connect(self) -> sqlite3.Connection:
        if not Path(self.db_path).exists():
            raise ZeroSourceError(f"taskd sqlite not found: {self.db_path}")
        uri = f"file:{self.db_path}?mode=ro"
        con = sqlite3.connect(uri, uri=True, timeout=self.timeout)
        con.row_factory = sqlite3.Row
        return con

    def ping(self) -> dict[str, Any]:
        con = self._connect()
        try:
            con.execute("SELECT 1").fetchone()
        finally:
            con.close()
        return {"ok": True, "pong": True}

    def fetch_tasks(self, limit: int = 1000) -> list[dict[str, Any]]:
        con = self._connect()
        try:
            rows = con.execute(
                "SELECT * FROM tasks ORDER BY created_at ASC LIMIT ?", (int(limit),)
            ).fetchall()
            return [dict(r) for r in rows]
        except sqlite3.Error as exc:
            raise ZeroSourceError(f"read tasks failed: {type(exc).__name__}: {exc}") from exc
        finally:
            con.close()

    def fetch_events(
        self,
        after_seq: int = 0,
        limit: int = EVENT_BATCH,
        task_id: str | None = None,
    ) -> list[dict[str, Any]]:
        con = self._connect()
        try:
            sql = (
                "SELECT seq, task_id, type, payload_json, created_at, delivered_at "
                "FROM task_events WHERE seq > ?"
            )
            args: list[Any] = [int(after_seq)]
            if task_id:
                sql += " AND task_id = ?"
                args.append(task_id)
            sql += " ORDER BY seq ASC LIMIT ?"
            args.append(int(limit))
            rows = con.execute(sql, args).fetchall()
            out: list[dict[str, Any]] = []
            for row in rows:
                item = dict(row)
                try:
                    payload = json.loads(item.pop("payload_json", "{}") or "{}")
                except ValueError:
                    payload = {}
                item["payload"] = payload if isinstance(payload, dict) else {}
                out.append(item)
            return out
        except sqlite3.Error as exc:
            raise ZeroSourceError(f"read task_events failed: {type(exc).__name__}: {exc}") from exc
        finally:
            con.close()

    def stats(self) -> dict[str, Any]:
        con = self._connect()
        try:
            states = {
                str(r[0]): int(r[1])
                for r in con.execute("SELECT state, COUNT(*) FROM tasks GROUP BY state")
            }
            max_seq = int(
                con.execute("SELECT COALESCE(MAX(seq),0) FROM task_events").fetchone()[0]
            )
            return {"states": states, "max_event_seq": max_seq}
        except sqlite3.Error as exc:
            raise ZeroSourceError(f"read stats failed: {type(exc).__name__}: {exc}") from exc
        finally:
            con.close()

    def probe(self) -> dict[str, Any]:
        info = dict(self.describe())
        try:
            self.ping()
            info.update({"online": True, "stats": self.stats()})
        except Exception as exc:  # noqa: BLE001
            info.update({"online": False, "error": f"{type(exc).__name__}: {exc}"})
        return info


class FixtureSource:
    """离线夹具源：结构与 taskd RPC/SQLite 返回一致，供单元测试使用。"""

    transport = "fixture"

    def __init__(
        self,
        tasks: list[dict[str, Any]] | None = None,
        events: list[dict[str, Any]] | None = None,
        source_key: str = "fixture",
    ):
        self.tasks = [dict(t) for t in (tasks or [])]
        self.events = [dict(e, payload=dict(e.get("payload") or {})) for e in (events or [])]
        self.source_key = source_key

    def describe(self) -> dict[str, Any]:
        return {"transport": self.transport, "path": "fixture", "present": True}

    def ping(self) -> dict[str, Any]:
        return {"ok": True, "pong": True}

    def fetch_tasks(self, limit: int = 1000) -> list[dict[str, Any]]:
        return [dict(t) for t in sorted(self.tasks, key=lambda t: t.get("created_at") or 0)[: int(limit)]]

    def fetch_events(
        self,
        after_seq: int = 0,
        limit: int = EVENT_BATCH,
        task_id: str | None = None,
    ) -> list[dict[str, Any]]:
        events = [e for e in self.events if _safe_int(e.get("seq")) > int(after_seq)]
        if task_id:
            events = [e for e in events if str(e.get("task_id")) == str(task_id)]
        events.sort(key=lambda e: _safe_int(e.get("seq")))
        return [
            dict(e, payload=dict(e.get("payload") or {}))
            for e in events[: int(limit)]
        ]

    def stats(self) -> dict[str, Any]:
        states: dict[str, int] = {}
        for task in self.tasks:
            key = str(task.get("state") or "queued")
            states[key] = states.get(key, 0) + 1
        return {
            "states": states,
            "max_event_seq": max([_safe_int(e.get("seq")) for e in self.events] or [0]),
        }

    def probe(self) -> dict[str, Any]:
        info = dict(self.describe())
        info.update({"online": True, "stats": self.stats()})
        return info


def resolve_source(
    source_key: str = DEFAULT_SOURCE_KEY,
    socket_path: str | Path | None = None,
    sqlite_path: str | Path | None = None,
    transport: str | None = None,
) -> Any:
    """按显式参数/环境变量/自动探测选择真实 taskd 数据源。"""
    if socket_path:
        return TaskdSocketSource(socket_path, source_key=source_key)
    if sqlite_path:
        return SqliteZeroSource(sqlite_path, source_key=source_key)
    mode = (transport or os.environ.get("NEXUS_ZERO_SOURCE") or "auto").lower()
    if mode == "socket":
        return TaskdSocketSource(DEFAULT_TASKD_SOCKET, source_key=source_key)
    if mode == "sqlite":
        return SqliteZeroSource(DEFAULT_TASKD_DB, source_key=source_key)
    # auto：优先本地 Unix socket（实测生产 taskd 直接可达），死了再尝试只读 SQLite
    if Path(DEFAULT_TASKD_SOCKET).exists():
        candidate = TaskdSocketSource(DEFAULT_TASKD_SOCKET, source_key=source_key)
        try:
            candidate.ping()
            return candidate
        except Exception:
            pass
    if Path(DEFAULT_TASKD_DB).exists():
        return SqliteZeroSource(DEFAULT_TASKD_DB, source_key=source_key)
    # 两者都不可用：返回 socket 源，probe 会给出精确错误
    return TaskdSocketSource(DEFAULT_TASKD_SOCKET, source_key=source_key)


# ---------------------------------------------------------------------------
# events.db：与 _insert_event_sync 兼容的写入 + 去重/游标/回放
# ---------------------------------------------------------------------------
def _ensure_bus_schema(con: sqlite3.Connection) -> None:
    con.execute(
        """CREATE TABLE IF NOT EXISTS task_events (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        ts INTEGER NOT NULL,
        type TEXT NOT NULL,
        agent TEXT NOT NULL,
        task_id TEXT NOT NULL,
        data TEXT NOT NULL
    )"""
    )
    con.execute("CREATE INDEX IF NOT EXISTS idx_events_ts ON task_events(ts)")
    # 适配器私有表：只记录去重与游标，不改变 task_events 兼容结构
    con.execute(
        """CREATE TABLE IF NOT EXISTS zero_bus_seen (
        source_key TEXT NOT NULL,
        zero_seq INTEGER NOT NULL,
        part TEXT NOT NULL,
        nexus_seq INTEGER,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (source_key, zero_seq, part)
    )"""
    )
    con.execute(
        """CREATE TABLE IF NOT EXISTS zero_bus_state (
        source_key TEXT PRIMARY KEY,
        last_seq INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        last_result TEXT
    )"""
    )


def ensure_events_db(db_path: str | Path = DEFAULT_EVENTS_DB) -> Path:
    path = Path(db_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    con = sqlite3.connect(str(path), timeout=5.0)
    try:
        con.execute("PRAGMA journal_mode=WAL")
        con.execute("PRAGMA busy_timeout=5000")
        _ensure_bus_schema(con)
        con.commit()
    finally:
        con.close()
    return path


def _insert_task_event_row(
    con: sqlite3.Connection, event: dict[str, Any]
) -> int:
    cur = con.execute(
        "INSERT INTO task_events(ts,type,agent,task_id,data) VALUES(?,?,?,?,?)",
        (
            int(event["ts"]),
            str(event["type"]),
            str(event["agent"]),
            str(event["task_id"]),
            json.dumps(event["data"], ensure_ascii=False),
        ),
    )
    return int(cur.lastrowid)


def replay_events(
    db_path: str | Path = DEFAULT_EVENTS_DB,
    after: int = 0,
    limit: int = 200,
    agent: str | None = AGENT,
    task_id: str | None = None,
) -> dict[str, Any]:
    """按 Nexus /api/events/history 语义回放事件（seq 单调、after 续接）。"""
    path = Path(db_path)
    limit = max(1, min(int(limit), 1000))
    after = max(0, int(after))
    if not path.exists():
        return {"events": [], "max_seq": 0, "after": after, "limit": limit}
    con = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=5.0)
    con.row_factory = sqlite3.Row
    try:
        max_seq = int(
            con.execute("SELECT COALESCE(MAX(seq),0) FROM task_events").fetchone()[0]
        )
        sql = "SELECT seq,ts,type,agent,task_id,data FROM task_events WHERE seq > ? AND seq <= ?"
        args: list[Any] = [after, max_seq]
        if agent:
            sql += " AND agent = ?"
            args.append(agent)
        if task_id:
            sql += " AND task_id = ?"
            args.append(task_id)
        sql += " ORDER BY seq ASC LIMIT ?"
        args.append(limit)
        rows = con.execute(sql, args).fetchall()
    except sqlite3.Error:
        return {"events": [], "max_seq": 0, "after": after, "limit": limit}
    finally:
        con.close()
    events: list[dict[str, Any]] = []
    for row in rows:
        try:
            data = json.loads(row["data"])
        except Exception:
            data = {}
        events.append(
            {
                "seq": int(row["seq"]),
                "ts": int(row["ts"]),
                "type": row["type"],
                "agent": row["agent"],
                "task_id": row["task_id"],
                "data": data,
            }
        )
    return {"events": events, "max_seq": max_seq, "after": after, "limit": limit}


# ---------------------------------------------------------------------------
# 同步核心
# ---------------------------------------------------------------------------
def sync_once(
    source: Any | None = None,
    db_path: str | Path = DEFAULT_EVENTS_DB,
    source_key: str | None = None,
    since_seq: int | None = None,
    full: bool = False,
    event_sink: Callable[[dict[str, Any]], Any] | None = None,
    insert_event: Callable[[str, str, str, dict[str, Any], int], int] | None = None,
) -> dict[str, Any]:
    """执行一次 Zero -> Nexus 同步。

    - 默认增量：读取零游标之后的事件；`full=True` 从头扫一遍并被去重表拦截。
    - `insert_event` 可注入自定义写入函数（etype, agent, task_id, data, ts）-> seq；
      默认直接写兼容 `_insert_event_sync` 的 task_events 表。
    - 去重键：(source_key, zero_seq, part)，重复运行/补扫不会重复写入事件。
    - `source_key` 默认取数据源自身 source_key，再退回全局 DEFAULT_SOURCE_KEY。
    """
    src = source if source is not None else resolve_source()
    key = source_key or getattr(src, "source_key", None) or DEFAULT_SOURCE_KEY
    started_ms = now_ms()
    errors: list[str] = []

    tasks: list[dict[str, Any]] = []
    try:
        tasks = list(src.fetch_tasks(limit=1000))
    except Exception as exc:  # noqa: BLE001
        errors.append(f"tasks: {type(exc).__name__}: {exc}")
    task_map = {str(t.get("id")): t for t in tasks if t.get("id")}

    path = ensure_events_db(db_path)
    con = sqlite3.connect(str(path), timeout=5.0, isolation_level=None)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("PRAGMA busy_timeout=5000")

    inserted = 0
    skipped = 0
    fetched_events = 0
    inserted_seqs: list[int] = []
    inserted_events: list[dict[str, Any]] = []
    fetched_tasks = len(tasks)
    stored_cursor = 0
    max_zero_seq = 0
    start_seq = 0
    try:
        _ensure_bus_schema(con)
        row = con.execute(
            "SELECT last_seq FROM zero_bus_state WHERE source_key=?", (key,)
        ).fetchone()
        stored_cursor = int(row["last_seq"]) if row else 0
        max_zero_seq = stored_cursor
        if full:
            start_seq = 0
        elif since_seq is not None:
            start_seq = max(0, int(since_seq))
        else:
            start_seq = stored_cursor
        after = start_seq

        while True:
            try:
                page = list(src.fetch_events(after_seq=after, limit=EVENT_BATCH))
            except Exception as exc:  # noqa: BLE001
                errors.append(f"events: {type(exc).__name__}: {exc}")
                break
            if not page:
                break
            page_sorted = sorted(page, key=lambda e: _safe_int(e.get("seq")))
            page_max = _safe_int(page_sorted[-1].get("seq"))
            if page_max <= after:
                # 防御：源不前进时不空转
                break
            new_for_sink: list[dict[str, Any]] = []
            if insert_event is None:
                con.execute("BEGIN IMMEDIATE")
                try:
                    for ev in page_sorted:
                        zero_seq = _safe_int(ev.get("seq"))
                        if zero_seq <= 0:
                            skipped += 1
                            continue
                        tid = str(ev.get("task_id") or "")
                        normalized = normalize_event(ev, task_map.get(tid))
                        for nev in normalized:
                            part = str(nev.get("part") or "event")
                            cur = con.execute(
                                "INSERT OR IGNORE INTO zero_bus_seen"
                                "(source_key,zero_seq,part,nexus_seq,created_at)"
                                " VALUES(?,?,?,?,?)",
                                (key, zero_seq, part, None, now_ms()),
                            )
                            if cur.rowcount == 0:
                                skipped += 1
                                continue
                            nexus_seq = _insert_task_event_row(con, nev)
                            con.execute(
                                "UPDATE zero_bus_seen SET nexus_seq=?"
                                " WHERE source_key=? AND zero_seq=? AND part=?",
                                (nexus_seq, key, zero_seq, part),
                            )
                            inserted += 1
                            inserted_seqs.append(nexus_seq)
                            sink_event = {
                                "seq": nexus_seq,
                                "ts": int(nev["ts"]),
                                "type": str(nev["type"]),
                                "agent": str(nev["agent"]),
                                "task_id": str(nev["task_id"]),
                                "data": nev["data"],
                            }
                            inserted_events.append(sink_event)
                            new_for_sink.append(sink_event)
                        fetched_events += 1
                        if zero_seq > max_zero_seq:
                            max_zero_seq = zero_seq
                    after = max(after, page_max)
                    con.execute(
                        "INSERT INTO zero_bus_state(source_key,last_seq,updated_at,last_result)"
                        " VALUES(?,?,?,?)"
                        " ON CONFLICT(source_key) DO UPDATE SET"
                        " last_seq=excluded.last_seq, updated_at=excluded.updated_at",
                        (key, max_zero_seq, now_ms(), None),
                    )
                    con.execute("COMMIT")
                except Exception:
                    con.execute("ROLLBACK")
                    raise
            else:
                # 注入模式：先在外部写入事件，再登记去重；不长时间持锁
                for ev in page_sorted:
                    zero_seq = _safe_int(ev.get("seq"))
                    if zero_seq <= 0:
                        skipped += 1
                        continue
                    tid = str(ev.get("task_id") or "")
                    normalized = normalize_event(ev, task_map.get(tid))
                    for nev in normalized:
                        part = str(nev.get("part") or "event")
                        seen = con.execute(
                            "SELECT 1 FROM zero_bus_seen"
                            " WHERE source_key=? AND zero_seq=? AND part=?",
                            (key, zero_seq, part),
                        ).fetchone()
                        if seen:
                            skipped += 1
                            continue
                        nexus_seq = int(
                            insert_event(
                                str(nev["type"]),
                                str(nev["agent"]),
                                str(nev["task_id"]),
                                nev["data"],
                                int(nev["ts"]),
                            )
                        )
                        con.execute(
                            "INSERT OR REPLACE INTO zero_bus_seen"
                            "(source_key,zero_seq,part,nexus_seq,created_at)"
                            " VALUES(?,?,?,?,?)",
                            (key, zero_seq, part, nexus_seq, now_ms()),
                        )
                        inserted += 1
                        inserted_seqs.append(nexus_seq)
                        sink_event = {
                            "seq": nexus_seq,
                            "ts": int(nev["ts"]),
                            "type": str(nev["type"]),
                            "agent": str(nev["agent"]),
                            "task_id": str(nev["task_id"]),
                            "data": nev["data"],
                        }
                        inserted_events.append(sink_event)
                        new_for_sink.append(sink_event)
                    fetched_events += 1
                    if zero_seq > max_zero_seq:
                        max_zero_seq = zero_seq
                after = max(after, page_max)
                con.execute(
                    "INSERT INTO zero_bus_state(source_key,last_seq,updated_at,last_result)"
                    " VALUES(?,?,?,?)"
                    " ON CONFLICT(source_key) DO UPDATE SET"
                    " last_seq=excluded.last_seq, updated_at=excluded.updated_at",
                    (key, max_zero_seq, now_ms(), None),
                )

            if event_sink:
                for sink_event in new_for_sink:
                    try:
                        event_sink(sink_event)
                    except Exception:
                        pass
            if len(page_sorted) < EVENT_BATCH:
                break

        result: dict[str, Any] = {
            "ok": not errors,
            "agent": AGENT,
            "source_key": key,
            "source": src.describe() if hasattr(src, "describe") else {"transport": "custom"},
            "db": str(path),
            "fetched_tasks": fetched_tasks,
            "fetched_events": fetched_events,
            "inserted": inserted,
            "skipped": skipped,
            "inserted_seqs": inserted_seqs,
            "cursor": max_zero_seq,
            "started_after": start_seq,
            "full": bool(full),
            "duration_ms": now_ms() - started_ms,
            "fetched_at": now_ms(),
            "errors": errors,
        }
        try:
            stored = {k: v for k, v in result.items() if k != "inserted_seqs"}
            con.execute(
                "INSERT INTO zero_bus_state(source_key,last_seq,updated_at,last_result)"
                " VALUES(?,?,?,?)"
                " ON CONFLICT(source_key) DO UPDATE SET"
                " last_seq=excluded.last_seq, updated_at=excluded.updated_at,"
                " last_result=excluded.last_result",
                (
                    key,
                    max_zero_seq,
                    now_ms(),
                    json.dumps(stored, ensure_ascii=False)[:8000],
                ),
            )
        except Exception:
            pass
        return result
    finally:
        con.close()


async def sync_once_async(**kwargs: Any) -> dict[str, Any]:
    return await asyncio.to_thread(sync_once, **kwargs)


async def run_sync_loop(
    service: "ZeroBusService | None" = None,
    interval: float = DEFAULT_SYNC_INTERVAL,
    stop_event: asyncio.Event | None = None,
    max_iterations: int | None = None,
    on_result: Callable[[dict[str, Any]], Any] | None = None,
) -> dict[str, Any] | None:
    """独立同步循环：每 interval 秒调用一次 service.sync()，可被 cancel/stop_event 停止。"""
    svc = service or default_service
    iterations = 0
    last: dict[str, Any] | None = None
    while True:
        if stop_event is not None and stop_event.is_set():
            return last
        try:
            last = await asyncio.to_thread(svc.sync)
            if on_result is not None:
                try:
                    on_result(last)
                except Exception:
                    pass
        except asyncio.CancelledError:
            raise
        except Exception:
            # 循环不因单次上游失败退出；具体错误在下一次 sync 结果/status 中可见
            last = {"ok": False, "errors": ["sync_loop iteration failed"]}
        iterations += 1
        if max_iterations is not None and iterations >= max_iterations:
            return last
        sleep_for = max(0.0, float(interval))
        if stop_event is not None:
            try:
                await asyncio.wait_for(stop_event.wait(), timeout=sleep_for)
                return last
            except asyncio.TimeoutError:
                pass
        else:
            await asyncio.sleep(sleep_for)


# ---------------------------------------------------------------------------
# 服务与 FastAPI 路由
# ---------------------------------------------------------------------------
class ZeroBusService:
    def __init__(
        self,
        source: Any | None = None,
        db_path: str | Path = DEFAULT_EVENTS_DB,
        source_key: str = DEFAULT_SOURCE_KEY,
        event_sink: Callable[[dict[str, Any]], Any] | None = None,
        transport: str | None = None,
    ):
        self._source = source
        self.db_path = Path(db_path)
        self.source_key = source_key
        self.event_sink = event_sink
        self.transport = transport

    @property
    def source(self) -> Any:
        if self._source is None:
            self._source = resolve_source(
                source_key=self.source_key, transport=self.transport
            )
        return self._source

    def set_source(self, source: Any | None) -> None:
        self._source = source

    def sync(self, full: bool = False, since_seq: int | None = None) -> dict[str, Any]:
        return sync_once(
            source=self.source,
            db_path=self.db_path,
            source_key=self.source_key,
            since_seq=since_seq,
            full=full,
            event_sink=self.event_sink,
        )

    def list_tasks(self, limit: int = 100, state: str | None = None) -> dict[str, Any]:
        raw_tasks = list(self.source.fetch_tasks(limit=1000))
        tasks = [normalize_task(t) for t in raw_tasks]
        if state:
            tasks = [t for t in tasks if t.get("state") == state]
        tasks.sort(key=lambda t: t.get("updated_at") or t.get("created_at") or 0, reverse=True)
        limit = max(1, min(int(limit), 1000))
        selected = tasks[:limit]
        active = [t for t in selected if t.get("state") in RUNNING_STATES]
        history = [t for t in selected if t.get("state") not in RUNNING_STATES]
        states: dict[str, int] = {}
        for t in tasks:
            key = str(t.get("state") or "unknown")
            states[key] = states.get(key, 0) + 1
        return {
            "ok": True,
            "agent": AGENT,
            "source": self.source.describe(),
            "source_key": self.source_key,
            "fetched_at": now_ms(),
            "count": len(selected),
            "total": len(tasks),
            "states": states,
            "tasks": selected,
            "active": active,
            "history": history,
            "scheduled": [],
            "errors": {},
        }

    def task_detail(self, task_id: str, include_events: bool = True) -> dict[str, Any]:
        raw_tasks = list(self.source.fetch_tasks(limit=1000))
        task = next((t for t in raw_tasks if str(t.get("id")) == str(task_id)), None)
        if task is None:
            raise ZeroTaskNotFound(task_id)
        view = normalize_task(task)
        view["result_text"] = "" if task.get("result_text") is None else str(task.get("result_text"))
        view["prompt"] = "" if task.get("prompt") is None else str(task.get("prompt"))
        events: list[dict[str, Any]] = []
        if include_events:
            raw_events = self.source.fetch_events(
                after_seq=0, task_id=str(task_id), limit=1000
            )
            for ev in sorted(raw_events, key=lambda e: _safe_int(e.get("seq"))):
                events.extend(normalize_event(ev, task))
        return {
            "ok": True,
            "agent": AGENT,
            "task": view,
            "events": events,
            "fetched_at": now_ms(),
        }

    def status(self) -> dict[str, Any]:
        probe = self.source.probe()
        bus: dict[str, Any] = {
            "db": str(self.db_path),
            "exists": self.db_path.exists(),
            "events": 0,
            "max_seq": 0,
            "seen": 0,
            "cursor": None,
            "last_sync": None,
        }
        if self.db_path.exists():
            try:
                con = sqlite3.connect(f"file:{self.db_path}?mode=ro", uri=True, timeout=5.0)
                con.row_factory = sqlite3.Row
                try:
                    bus["events"] = int(
                        con.execute(
                            "SELECT COUNT(*) FROM task_events WHERE agent=?", (AGENT,)
                        ).fetchone()[0]
                    )
                    bus["max_seq"] = int(
                        con.execute("SELECT COALESCE(MAX(seq),0) FROM task_events").fetchone()[0]
                    )
                    bus["seen"] = int(
                        con.execute(
                            "SELECT COUNT(*) FROM zero_bus_seen WHERE source_key=?",
                            (self.source_key,),
                        ).fetchone()[0]
                    )
                    row = con.execute(
                        "SELECT last_seq,updated_at,last_result FROM zero_bus_state"
                        " WHERE source_key=?",
                        (self.source_key,),
                    ).fetchone()
                    if row:
                        bus["cursor"] = int(row["last_seq"])
                        bus["last_sync_at"] = int(row["updated_at"])
                        try:
                            bus["last_sync"] = json.loads(row["last_result"] or "null")
                        except ValueError:
                            bus["last_sync"] = None
                finally:
                    con.close()
            except sqlite3.Error as exc:
                bus["error"] = f"{type(exc).__name__}: {exc}"
        return {
            "ok": bool(probe.get("online")),
            "agent": AGENT,
            "source": probe,
            "source_key": self.source_key,
            "bus": bus,
            "fetched_at": now_ms(),
        }

    def replay(
        self,
        after: int = 0,
        limit: int = 200,
        task_id: str | None = None,
        agent: str | None = AGENT,
    ) -> dict[str, Any]:
        return replay_events(
            self.db_path, after=after, limit=limit, agent=agent, task_id=task_id
        )


default_service = ZeroBusService()


def make_router(
    service: ZeroBusService | None = None,
    auth_dependency: Callable[..., Any] | None = None,
) -> Any:
    """构造 /api/zero/* 路由；主会话通过 app.include_router(...) 挂载。

    `auth_dependency` 可传 server.require_auth，也可在 include_router 时用
    dependencies=[Depends(require_auth)] 统一鉴权。
    """
    if APIRouter is None:  # pragma: no cover
        raise RuntimeError("FastAPI is required to build ZeroBus router")
    svc = service or default_service
    router = APIRouter(prefix="/api/zero", tags=["zero"])

    def deps() -> list[Any]:
        return [Depends(auth_dependency)] if auth_dependency is not None else []

    def _error(exc: Exception, status_code: int = 503) -> Any:
        return JSONResponse(
            {
                "ok": False,
                "agent": AGENT,
                "error": f"{type(exc).__name__}: {exc}",
                "source": svc.source.describe() if hasattr(svc.source, "describe") else {},
            },
            status_code=status_code,
        )

    @router.get("/status", dependencies=deps())
    async def api_zero_status() -> Any:
        try:
            return await asyncio.to_thread(svc.status)
        except Exception as exc:  # noqa: BLE001
            return _error(exc)

    @router.get("/tasks", dependencies=deps())
    async def api_zero_tasks(
        limit: int = Query(100, ge=1, le=1000),
        state: str | None = Query(None),
    ) -> Any:
        try:
            return await asyncio.to_thread(svc.list_tasks, limit, state)
        except Exception as exc:  # noqa: BLE001
            return _error(exc)

    @router.get("/tasks/{task_id}", dependencies=deps())
    async def api_zero_task_detail(task_id: str) -> Any:
        try:
            return await asyncio.to_thread(svc.task_detail, task_id, True)
        except ZeroTaskNotFound:
            return JSONResponse(
                {"ok": False, "agent": AGENT, "error": "task_not_found", "task_id": task_id},
                status_code=404,
            )
        except Exception as exc:  # noqa: BLE001
            return _error(exc)

    @router.post("/sync", dependencies=deps())
    async def api_zero_sync(
        full: bool = Query(False),
        since_seq: int | None = Query(None, ge=0),
    ) -> Any:
        try:
            result = await asyncio.to_thread(svc.sync, full, since_seq)
        except Exception as exc:  # noqa: BLE001
            return _error(exc)
        if not result.get("ok"):
            return JSONResponse(result, status_code=503)
        return result

    @router.get("/events", dependencies=deps())
    async def api_zero_events(
        after: int = Query(0, ge=0),
        limit: int = Query(200, ge=1, le=1000),
        task_id: str | None = Query(None),
    ) -> Any:
        try:
            return await asyncio.to_thread(svc.replay, after, limit, task_id)
        except Exception as exc:  # noqa: BLE001
            return _error(exc)

    return router


router = make_router(default_service)


# ---------------------------------------------------------------------------
# CLI（用于实测/证据/独立同步，不依赖 server.py）
# ---------------------------------------------------------------------------
def _build_cli_source(args: argparse.Namespace) -> Any:
    if getattr(args, "socket", None):
        return TaskdSocketSource(args.socket, source_key=args.source_key)
    if getattr(args, "taskd_db", None):
        return SqliteZeroSource(args.taskd_db, source_key=args.source_key)
    return resolve_source(source_key=args.source_key)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Zero taskd -> Nexus 事件总线适配器")
    sub = parser.add_subparsers(dest="cmd", required=True)

    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--db", default=str(DEFAULT_EVENTS_DB), help="Nexus events.db 路径")
    common.add_argument("--socket", default=None, help="taskd Unix socket 路径")
    common.add_argument("--taskd-db", dest="taskd_db", default=None, help="taskd SQLite 路径")
    common.add_argument("--source-key", dest="source_key", default=DEFAULT_SOURCE_KEY)

    p_sync = sub.add_parser("sync", parents=[common], help="执行一次或循环同步")
    p_sync.add_argument("--full", action="store_true", help="从头扫描并依赖去重表拦截")
    p_sync.add_argument("--since-seq", type=int, default=None)
    p_sync.add_argument("--interval", type=float, default=0.0, help=">0 时进入循环同步")
    p_sync.add_argument("--max-iterations", type=int, default=None)

    sub.add_parser("status", parents=[common], help="探测数据源与总线状态")

    p_replay = sub.add_parser("replay", parents=[common], help="回放 events.db 中 Zero 事件")
    p_replay.add_argument("--after", type=int, default=0)
    p_replay.add_argument("--limit", type=int, default=200)
    p_replay.add_argument("--task-id", default=None)
    p_replay.add_argument("--all-agents", action="store_true")

    args = parser.parse_args(argv)
    if args.cmd == "sync":
        svc = ZeroBusService(
            source=_build_cli_source(args),
            db_path=args.db,
            source_key=args.source_key,
        )
        if args.interval and args.interval > 0:
            async def _loop() -> dict[str, Any] | None:
                return await run_sync_loop(
                    svc,
                    interval=args.interval,
                    max_iterations=args.max_iterations,
                    on_result=lambda r: print(
                        json.dumps(
                            {k: r.get(k) for k in ("ok", "fetched_events", "inserted", "skipped", "cursor", "errors")},
                            ensure_ascii=False,
                        ),
                        flush=True,
                    ),
                )
            asyncio.run(_loop())
            return 0
        result = sync_once(
            source=svc.source,
            db_path=svc.db_path,
            source_key=svc.source_key,
            since_seq=args.since_seq,
            full=args.full,
        )
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result.get("ok") else 2
    if args.cmd == "status":
        svc = ZeroBusService(
            source=_build_cli_source(args),
            db_path=args.db,
            source_key=args.source_key,
        )
        print(json.dumps(svc.status(), ensure_ascii=False, indent=2))
        return 0
    if args.cmd == "replay":
        result = replay_events(
            args.db,
            after=args.after,
            limit=args.limit,
            agent=None if args.all_agents else AGENT,
            task_id=args.task_id,
        )
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
