#!/usr/bin/env python3
"""天枢 Nexus v0.4 · 工程中心 v2 + 任务中心 v2 路由模块。

设计约束：
- 不修改 server.py；由集成方 `app.include_router(build_router(...))` 接入。
- 工程中心读取 `prototype/data/projects_v2.json`（由 scripts/build_projects_v2.py 生成/校验），
  运行时再次校验证据路径，失效的在响应中标注 missing。
- 任务中心不伪造数据：通过注入的 get_tasks / get_task_detail / mac_tasks / codex_tasks
  回调组合真实任务，并从 prototype/.state/events.db 的 task_events 表只读补齐
  goal / stage / actions / deliverables / blockers；未知字段一律 null 或 []。
- 不读取、不打印任何凭据。
"""
from __future__ import annotations

import inspect
import json
import math
import os
import re
import sqlite3
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import JSONResponse

ROOT = Path(__file__).resolve().parent
DATA_FILE = ROOT / "data" / "projects_v2.json"
EVENTS_DB = Path(os.environ.get("NEXUS_EVENTS_DB", str(ROOT / ".state" / "events.db")))

# agent -> 执行设备映射（契约 §6：hermes/dsh→server；dsh-mac→mac；codex→codex-host；zero→zero）
DEVICE_BY_AGENT = {
    "hermes": "server",
    "dsh": "server",
    "dsh-mac": "mac",
    "codex": "codex-host",
    "zero": "zero",
}

TASK_FIELDS = [
    "id", "agent", "device", "kind", "title", "goal", "stage", "status",
    "started_at", "updated_at", "finished_at", "elapsed_sec",
    "actions", "completed", "results", "blockers", "consumption",
    "next_plan", "deliverables", "can_stop", "source",
]


def _now_ms() -> int:
    return int(time.time() * 1000)


def _error_text(exc: BaseException) -> str:
    return f"{type(exc).__name__}: {str(exc)[:180]}"


async def _call(fn, *args):
    if fn is None:
        return None
    res = fn(*args)
    if inspect.isawaitable(res):
        res = await res
    return res


# ---------------------------------------------------------------------------
# 工程中心 v2
# ---------------------------------------------------------------------------
def _path_exists(path: str) -> bool:
    if not isinstance(path, str) or not path:
        return False
    p = Path(path)
    if not p.is_absolute():
        p = ROOT / p
    return p.exists()


def _project_missing(project: dict[str, Any]) -> list[str]:
    missing: list[str] = []
    seen: set[str] = set()

    def chk(path: Any) -> None:
        if not isinstance(path, str) or not path:
            return
        if path.startswith("http://") or path.startswith("https://"):
            return
        if path in seen:
            return
        if not _path_exists(path):
            seen.add(path)
            missing.append(path)

    for ev in project.get("evidence") or []:
        if isinstance(ev, dict):
            chk(ev.get("path"))
    for dim in ("capabilities", "assets", "outcomes", "issues", "next_actions"):
        for item in project.get(dim) or []:
            if isinstance(item, dict):
                chk(item.get("evidence"))
    for doc in (project.get("secondary") or {}).get("docs") or []:
        if isinstance(doc, dict):
            chk(doc.get("path"))
    return missing


def load_projects() -> list[dict[str, Any]]:
    try:
        raw = json.loads(DATA_FILE.read_text(encoding="utf-8"))
    except Exception:
        return []
    projects = raw.get("projects") if isinstance(raw, dict) else raw
    if not isinstance(projects, list):
        return []
    out: list[dict[str, Any]] = []
    for p in projects:
        if not isinstance(p, dict):
            continue
        item = json.loads(json.dumps(p, ensure_ascii=False))
        missing = _project_missing(item)
        item["missing_evidence"] = missing
        if missing:
            for ev in item.get("evidence") or []:
                if isinstance(ev, dict) and ev.get("path") in missing:
                    ev["missing"] = True
        out.append(item)
    return out


def _project_md_path(project: dict[str, Any]) -> str | None:
    for asset in project.get("assets") or []:
        if isinstance(asset, dict) and asset.get("kind") == "project_md":
            loc = asset.get("location")
            if isinstance(loc, str) and loc:
                return loc
    for doc in (project.get("secondary") or {}).get("docs") or []:
        if isinstance(doc, dict) and isinstance(doc.get("path"), str):
            return doc["path"]
    return None


def _project_keywords(project: dict[str, Any]) -> list[str]:
    kws: list[str] = []
    for alias in project.get("aliases") or []:
        if isinstance(alias, str) and len(alias) >= 2:
            kws.append(alias.lower())
    name = project.get("name") or ""
    for part in re.split(r"[\s/·、（）()\-_]+", name):
        if len(part) >= 2:
            kws.append(part.lower())
    return list(dict.fromkeys(kws))


def _project_hit(project: dict[str, Any], text: str) -> bool:
    t = (text or "").lower()
    return any(k in t for k in _project_keywords(project))


def _find_project(projects: list[dict[str, Any]], project_id: str) -> dict[str, Any] | None:
    key = (project_id or "").strip()
    if not key:
        return None
    for p in projects:
        if p.get("id") == key:
            return p
    low = key.lower()
    for p in projects:
        if str(p.get("id") or "").lower() == low:
            return p
        for alias in p.get("aliases") or []:
            if str(alias).lower() == low:
                return p
    return None


def projects_payload() -> dict[str, Any]:
    return {"projects": load_projects(), "fetched_at": _now_ms()}


# ---------------------------------------------------------------------------
# 任务中心 v2 · 事件读取与归一
# ---------------------------------------------------------------------------
def _parse_event_data(raw: Any) -> Any:
    if isinstance(raw, (dict, list)):
        return raw
    if raw is None:
        return {}
    try:
        return json.loads(raw)
    except Exception:
        return raw


def load_task_events(agent: str, task_id: str) -> list[dict[str, Any]]:
    """只读 events.db 的 task_events，返回 [{seq,ts,type,data}] 按 seq 升序。"""
    if not EVENTS_DB.exists():
        return []
    con = None
    try:
        con = sqlite3.connect(f"file:{EVENTS_DB}?mode=ro", uri=True, timeout=2)
        rows = con.execute(
            "select seq, ts, type, data from task_events where agent=? and task_id=? order by seq asc",
            (str(agent), str(task_id)),
        ).fetchall()
    except Exception:
        return []
    finally:
        if con is not None:
            try:
                con.close()
            except Exception:
                pass
    out: list[dict[str, Any]] = []
    for seq, ts, etype, data in rows:
        out.append({"seq": seq, "ts": ts, "type": etype, "data": _parse_event_data(data)})
    return out


def _iso_to_epoch_ms(text: str) -> int | None:
    """Parse an ISO-8601-like string into epoch milliseconds; never raises."""
    raw = text.strip()
    if not raw:
        return None
    normalized = raw
    if len(normalized) > 10 and normalized[10] == " ":
        normalized = normalized[:10] + "T" + normalized[11:]
    if normalized.endswith(("Z", "z")):
        normalized = normalized[:-1] + "+00:00"
    # Allow +0800 (no colon) and arbitrary fractional-second digits.
    normalized = re.sub(r"([+-]\d{2})(\d{2})$", r"\1:\2", normalized)
    m = re.match(r"^(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2})(\.\d+)(.*)$", normalized)
    if m:
        frac = (m.group(2)[1:] + "000000")[:6]
        normalized = f"{m.group(1)}.{frac}{m.group(3)}"
    dt: datetime | None = None
    try:
        dt = datetime.fromisoformat(normalized)
    except Exception:
        for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d"):
            try:
                dt = datetime.strptime(raw, fmt)
                break
            except Exception:
                dt = None
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    try:
        return int(round(dt.timestamp() * 1000))
    except (OverflowError, OSError, ValueError):
        return None


def _to_epoch_ms(value: Any) -> int | None:
    """Normalize any task time value to epoch milliseconds (int) or None.

    - int/float: values with abs < 1e11 are treated as seconds (existing server
      contract) and multiplied by 1000; larger values are already milliseconds.
    - numeric strings follow the same rule.
    - ISO-8601 strings (fractional seconds, Z / +08:00, space or T separator)
      are parsed to UTC epoch milliseconds.
    - None / bool / empty / invalid values become None; never raises.
    """
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        x = float(value)
        if not math.isfinite(x):
            return None
        ms = x * 1000.0 if abs(x) < 1e11 else x
        try:
            return int(round(ms))
        except (OverflowError, ValueError):
            return None
    if isinstance(value, str):
        s = value.strip()
        if not s:
            return None
        try:
            x = float(s)
        except ValueError:
            x = None
        if x is not None:
            if not math.isfinite(x):
                return None
            ms = x * 1000.0 if abs(x) < 1e11 else x
            try:
                return int(round(ms))
            except (OverflowError, ValueError):
                return None
        return _iso_to_epoch_ms(s)
    return None


def _to_epoch_seconds(value: Any) -> float | None:
    ms = _to_epoch_ms(value)
    return None if ms is None else ms / 1000.0


def _elapsed_sec(started_at: Any, finished_at: Any) -> int | None:
    s = _to_epoch_ms(started_at)
    f = _to_epoch_ms(finished_at)
    if s is None or f is None:
        return None
    return max(0, int(round((f - s) / 1000.0)))


def _num_or_none(value: Any) -> int | float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if isinstance(value, float) and value != value:
        return None
    return value


def _extract_tokens(value: Any) -> int | float | None:
    v = _num_or_none(value)
    if v is not None:
        return v
    if isinstance(value, dict):
        for key in ("total", "total_tokens", "tokens", "totalTokens"):
            v = _num_or_none(value.get(key))
            if v is not None:
                return v
    return None


def _consumption_from(raw: dict[str, Any], source_default: str) -> dict[str, Any] | None:
    tokens: int | float | None = None
    cost: int | float | None = None
    source: str | None = None
    cons = raw.get("consumption")
    if isinstance(cons, dict):
        tokens = _extract_tokens(cons.get("tokens"))
        cost = _num_or_none(cons.get("cost_usd"))
        if cost is None:
            cost = _num_or_none(cons.get("cost"))
        src = cons.get("source")
        if isinstance(src, str) and src:
            source = src
    if tokens is None:
        tokens = _extract_tokens(raw.get("tokens"))
    if cost is None:
        cost = _num_or_none(raw.get("cost_usd"))
        if cost is None:
            cost = _num_or_none(raw.get("cost"))
    if source is None:
        for key in ("consumption_source", "usage_source"):
            val = raw.get(key)
            if isinstance(val, str) and val:
                source = val
                break
    if tokens is None and cost is None:
        return None
    out: dict[str, Any] = {}
    if tokens is not None:
        out["tokens"] = tokens
    if cost is not None:
        out["cost_usd"] = cost
    out["source"] = source or source_default
    return out


def _clean_deliverable(item: Any) -> dict[str, Any] | None:
    if not isinstance(item, dict):
        return None
    name = item.get("name") or item.get("title")
    if not name:
        name = "交付物"
    out: dict[str, Any] = {"name": str(name)}
    if item.get("text") is not None:
        text = item.get("text")
        out["text"] = text if isinstance(text, str) else str(text)
    if item.get("url"):
        out["url"] = str(item.get("url"))
    return out


def _clean_action(item: Any) -> dict[str, Any] | None:
    if not isinstance(item, dict):
        return None
    name = item.get("name") or item.get("tool") or item.get("label")
    if not name:
        return None
    raw_ts = item.get("ts") if item.get("ts") is not None else item.get("time")
    out: dict[str, Any] = {
        "ts": _to_epoch_ms(raw_ts),
        "name": str(name),
        "detail": str(item.get("detail") or "") if item.get("detail") is not None else "",
    }
    status = item.get("status")
    if isinstance(status, str) and status:
        out["status"] = status
    return out


def _clean_completed(raw: Any) -> list[str]:
    out: list[str] = []
    if not isinstance(raw, list):
        return out
    for item in raw:
        if isinstance(item, str) and item.strip():
            out.append(item.strip())
        elif isinstance(item, dict):
            label = item.get("label") or item.get("name") or item.get("title")
            if isinstance(label, str) and label.strip():
                out.append(label.strip())
    return out


def _clean_blockers(raw: Any) -> list[str]:
    out: list[str] = []
    if not isinstance(raw, list):
        return out
    for item in raw:
        if isinstance(item, str) and item.strip():
            out.append(item.strip())
        elif isinstance(item, dict):
            label = item.get("reason") or item.get("message") or item.get("label")
            if isinstance(label, str) and label.strip():
                out.append(label.strip())
    return out


def _normalize_task(
    raw: dict[str, Any],
    default_agent: str | None = None,
    container: str | None = None,
    events: list[dict[str, Any]] | None = None,
    source_default: str = "unknown",
) -> dict[str, Any]:
    events = events or []
    agent = str(raw.get("agent") or default_agent or "").strip()
    task_id = str(raw.get("id") or raw.get("task_id") or raw.get("session_id") or raw.get("sessionId") or "")

    created = next((e for e in events if e.get("type") == "task.created"), None)
    created_data = created.get("data") if isinstance(created, dict) and isinstance(created.get("data"), dict) else {}
    stage_events = [e for e in events if e.get("type") == "task.stage"]
    latest_stage_data = (
        stage_events[-1].get("data")
        if stage_events and isinstance(stage_events[-1].get("data"), dict)
        else {}
    )
    terminal_events = [
        e for e in events
        if e.get("type") in ("task.completed", "task.failed", "task.cancelled")
    ]
    terminal = terminal_events[-1] if terminal_events else None

    title = raw.get("title") or raw.get("name") or created_data.get("title")
    if title is not None:
        title = str(title)

    goal = created_data.get("goal") or raw.get("goal") or title
    if goal is not None:
        goal = str(goal)

    stage = raw.get("stage")
    if stage is None:
        stage = latest_stage_data.get("stage")
    if stage is None:
        stage = created_data.get("stage")
    if stage is not None:
        stage = str(stage)

    status = raw.get("status")
    if status is None and terminal is not None:
        status = {
            "task.completed": "completed",
            "task.failed": "failed",
            "task.cancelled": "cancelled",
        }.get(str(terminal.get("type")))
    if status is None:
        status = created_data.get("status")
    if status is None:
        status = raw.get("state")
    if status is not None:
        status = str(status)

    started_at = raw.get("started_at")
    if started_at is None:
        started_at = raw.get("created_at")
    if started_at is None:
        started_at = created_data.get("started_at")
    if started_at is None and created is not None:
        started_at = created.get("ts")

    updated_at = raw.get("updated_at")
    if updated_at is None:
        updated_at = created_data.get("updated_at")

    finished_at = raw.get("finished_at")
    if finished_at is None and terminal is not None:
        finished_at = terminal.get("ts")

    actions: list[dict[str, Any]] = []
    for ev in events:
        if ev.get("type") != "task.tool" or not isinstance(ev.get("data"), dict):
            continue
        d = ev.get("data") or {}
        name = d.get("name") or d.get("tool")
        if not name:
            continue
        act: dict[str, Any] = {
            "ts": _to_epoch_ms(ev.get("ts")),
            "name": str(name),
            "detail": str(d.get("detail")) if d.get("detail") is not None else str(d.get("phase") or ""),
        }
        st = d.get("status") or d.get("phase")
        if isinstance(st, str) and st:
            act["status"] = st
        actions.append(act)
    if not actions and isinstance(raw.get("actions"), list):
        actions = [a for a in (_clean_action(x) for x in raw["actions"]) if a]

    completed = _clean_completed(raw.get("completed"))

    results = [r for r in (_clean_deliverable(x) for x in (raw.get("results") or [])) if r] if isinstance(raw.get("results"), list) else []

    blockers = _clean_blockers(raw.get("blockers"))
    for ev in events:
        if ev.get("type") == "task.failed" and isinstance(ev.get("data"), dict):
            reason = ev["data"].get("reason")
            if reason is not None and str(reason).strip() and str(reason).strip() not in blockers:
                blockers.append(str(reason).strip())

    deliverables: list[dict[str, Any]] = []
    for ev in events:
        if ev.get("type") != "task.deliverable" or not isinstance(ev.get("data"), dict):
            continue
        item = _clean_deliverable(ev["data"])
        if item:
            deliverables.append(item)
    if not deliverables and isinstance(raw.get("deliverables"), list):
        deliverables = [d for d in (_clean_deliverable(x) for x in raw["deliverables"]) if d]

    kind = raw.get("kind")
    if kind is None:
        if container == "scheduled":
            kind = "scheduled"
        elif container in ("active", "tasks", "history"):
            kind = "session"
    if kind is not None:
        kind = str(kind)

    device = raw.get("device") if raw.get("device") else DEVICE_BY_AGENT.get(agent)
    if device is not None:
        device = str(device)

    if raw.get("consumption") is None and raw.get("tokens") is None and terminal is not None:
        tdata = terminal.get("data") if isinstance(terminal.get("data"), dict) else {}
        usage = tdata.get("usage") if isinstance(tdata.get("usage"), dict) else None
        tok = tdata.get("tokens")
        if tok is None and usage:
            tok = usage.get("total")
            if tok is None:
                try:
                    tok = sum(int(usage.get(k) or 0) for k in ("input", "output"))
                except Exception:
                    tok = None
        if tok is not None:
            raw = {**raw, "tokens": tok, "consumption_source": "events.task_events"}

    next_plan = raw.get("next_plan") if isinstance(raw.get("next_plan"), str) else None
    can_stop = bool(raw.get("can_stop")) if isinstance(raw.get("can_stop"), bool) else False
    source = raw.get("source") if isinstance(raw.get("source"), str) and raw.get("source") else source_default

    started_ms = _to_epoch_ms(started_at)
    updated_ms = _to_epoch_ms(updated_at)
    finished_ms = _to_epoch_ms(finished_at)

    task = {
        "id": task_id,
        "agent": agent,
        "device": device,
        "kind": kind,
        "title": title,
        "goal": goal,
        "stage": stage,
        "status": status,
        "started_at": started_ms,
        "updated_at": updated_ms,
        "finished_at": finished_ms,
        "elapsed_sec": _elapsed_sec(started_ms, finished_ms),
        "actions": actions,
        "completed": completed,
        "results": results,
        "blockers": blockers,
        "consumption": _consumption_from(raw, source),
        "next_plan": next_plan,
        "deliverables": deliverables,
        "can_stop": can_stop,
        "source": source,
    }
    # 保持契约字段顺序
    return {k: task[k] for k in TASK_FIELDS}


def _raw_identity(raw: Any, default_agent: str | None) -> tuple[str, str]:
    if not isinstance(raw, dict):
        return "", ""
    agent = str(raw.get("agent") or default_agent or "").strip()
    tid = raw.get("id") or raw.get("task_id") or raw.get("session_id") or raw.get("sessionId")
    return agent, str(tid) if tid is not None else ""


async def _gather_sources(
    get_tasks=None,
    mac_tasks=None,
    codex_tasks=None,
) -> tuple[list[Any], list[Any], list[Any], list[Any], list[Any], dict[str, Any]]:
    errors: dict[str, Any] = {}
    raw = None
    if get_tasks is not None:
        try:
            raw = await _call(get_tasks)
        except Exception as exc:  # noqa: BLE001
            errors["tasks"] = _error_text(exc)
            raw = None
    if isinstance(raw, list):
        active_raw, scheduled_raw, history_raw = raw, [], []
    elif isinstance(raw, dict):
        active_raw = raw.get("active") if isinstance(raw.get("active"), list) else []
        scheduled_raw = raw.get("scheduled") if isinstance(raw.get("scheduled"), list) else []
        history_raw = raw.get("history") if isinstance(raw.get("history"), list) else []
        if isinstance(raw.get("errors"), dict):
            for k, v in raw["errors"].items():
                if v is not None:
                    errors[str(k)] = v
    else:
        active_raw, scheduled_raw, history_raw = [], [], []

    mac_raw: list[Any] = []
    if mac_tasks is not None:
        try:
            res = await _call(mac_tasks)
            if isinstance(res, list):
                mac_raw = res
        except Exception as exc:  # noqa: BLE001
            errors["mac_tasks"] = _error_text(exc)
    codex_raw: list[Any] = []
    if codex_tasks is not None:
        try:
            res = await _call(codex_tasks)
            if isinstance(res, list):
                codex_raw = res
        except Exception as exc:  # noqa: BLE001
            errors["codex_tasks"] = _error_text(exc)
    return active_raw, scheduled_raw, history_raw, mac_raw, codex_raw, errors


def _normalize_extra(
    raw_list: list[Any],
    default_agent: str,
    container: str,
    source_default: str,
    out: list[dict[str, Any]],
) -> None:
    for raw in raw_list:
        agent, tid = _raw_identity(raw, default_agent)
        if not agent or not tid:
            continue
        events = load_task_events(agent, tid)
        out.append(_normalize_task(raw, default_agent=default_agent, container=container, events=events, source_default=source_default))


async def build_tasks_payload(
    get_tasks=None,
    mac_tasks=None,
    codex_tasks=None,
) -> dict[str, Any]:
    active_raw, scheduled_raw, history_raw, mac_raw, codex_raw, errors = await _gather_sources(
        get_tasks=get_tasks, mac_tasks=mac_tasks, codex_tasks=codex_tasks
    )
    active: list[dict[str, Any]] = []
    scheduled: list[dict[str, Any]] = []
    history: list[dict[str, Any]] = []

    for raw in active_raw:
        agent, tid = _raw_identity(raw, None)
        if not agent or not tid:
            continue
        events = load_task_events(agent, tid)
        active.append(_normalize_task(raw, container="active", events=events, source_default="server._tasks_cached"))
    for raw in scheduled_raw:
        agent, tid = _raw_identity(raw, None)
        if not agent or not tid:
            continue
        events = load_task_events(agent, tid)
        scheduled.append(_normalize_task(raw, container="scheduled", events=events, source_default="server._tasks_cached"))
    for raw in history_raw:
        agent, tid = _raw_identity(raw, None)
        if not agent or not tid:
            continue
        events = load_task_events(agent, tid)
        history.append(_normalize_task(raw, container="history", events=events, source_default="server._tasks_cached"))

    def _merge_extra(raw_list: list[Any], default_agent: str, source_default: str) -> None:
        seen = {(_raw_identity(x, None)) for x in active + history}
        for raw in raw_list:
            agent, tid = _raw_identity(raw, default_agent)
            if not agent or not tid or (agent, tid) in seen:
                continue
            events = load_task_events(agent, tid)
            task = _normalize_task(raw, default_agent=default_agent, container="tasks",
                                   events=events, source_default=source_default)
            status = str(task.get("status") or "").lower()
            terminal = status in ("completed", "failed", "cancelled", "done", "error", "resolved", "success") or (not status and bool(task.get("finished_at")))
            (history if terminal else active).append(task)
            seen.add((agent, tid))

    _merge_extra(mac_raw, "dsh-mac", "dsh_mac_api")
    _merge_extra(codex_raw, "codex", "codex_api")
    active.sort(key=lambda x: x.get("updated_at") or x.get("started_at") or 0, reverse=True)
    history.sort(key=lambda x: x.get("updated_at") or x.get("finished_at") or x.get("started_at") or 0, reverse=True)

    return {
        "tasks": active,
        "scheduled": scheduled,
        "history": history,
        "errors": errors,
        "fetched_at": _now_ms(),
    }


def _merge_detail_task(raw_task: dict[str, Any] | None, detail_result: Any) -> tuple[dict[str, Any] | None, Any]:
    if not isinstance(detail_result, dict):
        return raw_task, None
    timeline = detail_result.get("timeline") if isinstance(detail_result.get("timeline"), list) else None
    if detail_result.get("error") in ("not_found", "unsupported_agent"):
        return raw_task, timeline
    base: dict[str, Any] = dict(raw_task or {})
    task_obj = detail_result.get("task")
    if isinstance(task_obj, dict):
        base.update(task_obj)
    else:
        for k in TASK_FIELDS:
            if k in detail_result and detail_result[k] is not None:
                base[k] = detail_result[k]
        protocol = detail_result.get("protocol")
        if isinstance(protocol, dict):
            for key in ("goal", "stage", "started_at", "finished_at", "next_plan"):
                if base.get(key) is None and protocol.get(key) is not None:
                    base[key] = protocol.get(key)
            for key in ("deliverables", "completed", "blockers", "results"):
                if isinstance(protocol.get(key), list) and protocol.get(key):
                    base[key] = protocol.get(key)
            if base.get("tokens") is None and protocol.get("tokens") is not None:
                base["tokens"] = protocol.get("tokens")
            if base.get("cost") is None and protocol.get("cost") is not None:
                base["cost"] = protocol.get("cost")
        for key in ("title", "id", "agent", "kind", "can_stop"):
            if base.get(key) is None and detail_result.get(key) is not None:
                base[key] = detail_result.get(key)
    return base, timeline


def _synthesize_task_from_events(agent: str, task_id: str, events: list[dict[str, Any]]) -> dict[str, Any]:
    created = next((e for e in events if e.get("type") == "task.created"), None)
    created_data = created.get("data") if isinstance(created, dict) and isinstance(created.get("data"), dict) else {}
    stage_events = [e for e in events if e.get("type") == "task.stage"]
    latest_stage = (
        stage_events[-1].get("data") if stage_events and isinstance(stage_events[-1].get("data"), dict) else {}
    )
    terminal = None
    for ev in reversed(events):
        if ev.get("type") in ("task.completed", "task.failed", "task.cancelled"):
            terminal = ev
            break
    raw: dict[str, Any] = {
        "id": task_id,
        "agent": agent,
        "title": created_data.get("title"),
        "stage": latest_stage.get("stage") or created_data.get("stage"),
        "status": latest_stage.get("status"),
        "started_at": created_data.get("started_at") or (created.get("ts") if created else None),
        "source": "events.db.task_events",
    }
    if terminal is not None:
        raw["finished_at"] = terminal.get("ts")
        tdata = terminal.get("data") if isinstance(terminal.get("data"), dict) else {}
        raw["status"] = tdata.get("status") or {
            "task.completed": "completed",
            "task.failed": "failed",
            "task.cancelled": "cancelled",
        }.get(str(terminal.get("type")))
        if tdata.get("stage"):
            raw["stage"] = tdata.get("stage")
        usage = tdata.get("usage") if isinstance(tdata.get("usage"), dict) else None
        tok = tdata.get("tokens")
        if tok is None and usage:
            tok = usage.get("total")
            if tok is None:
                try:
                    tok = sum(int(usage.get(k) or 0) for k in ("input", "output"))
                except Exception:
                    tok = None
        if tok is not None:
            raw["tokens"] = tok
            raw["consumption_source"] = "events.task_events"
    if raw.get("status") is None:
        raw["status"] = created_data.get("status")
    return raw


async def build_task_detail(
    agent: str,
    task_id: str,
    get_tasks=None,
    get_task_detail=None,
    mac_tasks=None,
    codex_tasks=None,
) -> tuple[dict[str, Any] | None, dict[str, Any]]:
    errors: dict[str, Any] = {}
    active_raw, scheduled_raw, history_raw, mac_raw, codex_raw, source_errors = await _gather_sources(
        get_tasks=get_tasks, mac_tasks=mac_tasks, codex_tasks=codex_tasks
    )
    errors.update(source_errors)

    raw_task: dict[str, Any] | None = None
    origin_source = "server._tasks_cached"
    container = "active"
    candidates: list[tuple[list[Any], str | None, str, str]] = [
        (active_raw, None, "active", "server._tasks_cached"),
        (scheduled_raw, None, "scheduled", "server._tasks_cached"),
        (history_raw, None, "history", "server._tasks_cached"),
        (mac_raw, "dsh-mac", "tasks", "dsh_mac_api"),
        (codex_raw, "codex", "tasks", "codex_api"),
    ]
    for raw_list, default_agent, cont, src in candidates:
        for raw in raw_list:
            a, tid = _raw_identity(raw, default_agent)
            if a == agent and tid == task_id:
                raw_task = raw
                container = cont
                origin_source = src
                break
        if raw_task is not None:
            break

    events = load_task_events(agent, task_id)
    detail_result = None
    if get_task_detail is not None:
        try:
            detail_result = await _call(get_task_detail, agent, task_id)
        except Exception as exc:  # noqa: BLE001
            errors["detail"] = _error_text(exc)
        if detail_result is not None:
            merged, timeline_extra = _merge_detail_task(raw_task, detail_result)
            if merged is not None:
                raw_task = merged
                if origin_source == "server._tasks_cached" and raw_task is not None:
                    origin_source = "server._tasks_cached + get_task_detail"
                if not raw_task.get("source"):
                    raw_task["source"] = "get_task_detail"
            # timeline 来自 detail 回调，放入返回体（可选字段）
        else:
            timeline_extra = None
    else:
        timeline_extra = None

    if raw_task is None and events:
        raw_task = _synthesize_task_from_events(agent, task_id, events)
        origin_source = "events.db.task_events"

    if raw_task is None:
        return None, errors

    raw_task = dict(raw_task)
    if not raw_task.get("id"):
        raw_task["id"] = task_id
    if not raw_task.get("agent"):
        raw_task["agent"] = agent

    task = _normalize_task(
        raw_task,
        default_agent=agent,
        container=container,
        events=events,
        source_default=origin_source if origin_source != "server._tasks_cached + get_task_detail" else "get_task_detail",
    )
    normalized_events: list[Any] = []
    for ev in events:
        if isinstance(ev, dict):
            item = dict(ev)
            item["ts"] = _to_epoch_ms(item.get("ts"))
            normalized_events.append(item)
        else:
            normalized_events.append(ev)
    payload: dict[str, Any] = {
        "task": task,
        "events": normalized_events,
    }
    if timeline_extra is not None:
        if isinstance(timeline_extra, list):
            timeline_out: list[Any] = []
            for entry in timeline_extra:
                if isinstance(entry, dict):
                    item = dict(entry)
                    if "ts" in item:
                        item["ts"] = _to_epoch_ms(item.get("ts"))
                    timeline_out.append(item)
                else:
                    timeline_out.append(entry)
            payload["timeline"] = timeline_out
        else:
            payload["timeline"] = timeline_extra
    return payload, errors


# ---------------------------------------------------------------------------
# 路由
# ---------------------------------------------------------------------------
def build_router(
    auth_dependency=None,
    get_tasks=None,
    get_task_detail=None,
    mac_tasks=None,
    codex_tasks=None,
) -> APIRouter:
    """构建 v2 工程/任务中心路由。

    参数全部可选，便于离线测试与 server.py 集成时注入：
      - auth_dependency: FastAPI Depends 依赖（如 server.require_auth）
      - get_tasks: 可同步/异步回调，返回 server._tasks_cached() 形状 dict
      - get_task_detail(agent, id): 可同步/异步回调
      - mac_tasks / codex_tasks: 可同步/异步回调，返回 list[dict]
    """
    deps = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter(tags=["v2-projects-tasks"], dependencies=deps)

    @router.get("/api/projects/v2")
    async def api_projects_v2():
        return projects_payload()

    @router.get("/api/projects/v2/{project_id}")
    async def api_project_v2_detail(project_id: str):
        projects = load_projects()
        project = _find_project(projects, project_id)
        if project is None:
            return JSONResponse({"error": "not_found", "detail": "未找到该项目"}, status_code=404)
        md_path = _project_md_path(project)
        project_md = ""
        if md_path and _path_exists(md_path):
            try:
                project_md = Path(md_path).read_text(encoding="utf-8", errors="ignore")[:24000]
            except Exception:
                project_md = ""
        related_sessions = (project.get("secondary") or {}).get("sessions") or []
        related_tasks: list[dict[str, Any]] = []
        if get_tasks is not None:
            try:
                raw = await _call(get_tasks)
                raw_active = raw.get("active") if isinstance(raw, dict) and isinstance(raw.get("active"), list) else []
                raw_sched = raw.get("scheduled") if isinstance(raw, dict) and isinstance(raw.get("scheduled"), list) else []
                for item in raw_active + raw_sched:
                    if not isinstance(item, dict):
                        continue
                    text = f"{item.get('title') or ''} {item.get('goal') or ''} {item.get('detail') or ''}"
                    if not _project_hit(project, text):
                        continue
                    agent, tid = _raw_identity(item, None)
                    if not agent or not tid:
                        continue
                    events = load_task_events(agent, tid)
                    related_tasks.append(_normalize_task(item, container="active", events=events, source_default="server._tasks_cached"))
                    if len(related_tasks) >= 10:
                        break
            except Exception:
                related_tasks = []
        return {
            "project": project,
            "project_md": project_md,
            "related_sessions": related_sessions if isinstance(related_sessions, list) else [],
            "related_tasks": related_tasks,
            "fetched_at": _now_ms(),
        }

    @router.get("/api/tasks/v2")
    async def api_tasks_v2():
        return await build_tasks_payload(get_tasks=get_tasks, mac_tasks=mac_tasks, codex_tasks=codex_tasks)

    @router.get("/api/tasks/v2/{agent}/{task_id}")
    async def api_task_v2_detail(agent: str, task_id: str):
        payload, _errors = await build_task_detail(
            agent,
            task_id,
            get_tasks=get_tasks,
            get_task_detail=get_task_detail,
            mac_tasks=mac_tasks,
            codex_tasks=codex_tasks,
        )
        if payload is None:
            return JSONResponse({"error": "not_found", "detail": "未找到该任务"}, status_code=404)
        return payload

    return router


__all__ = [
    "build_router",
    "build_tasks_payload",
    "build_task_detail",
    "load_projects",
    "load_task_events",
    "projects_payload",
    "DEVICE_BY_AGENT",
    "TASK_FIELDS",
]
