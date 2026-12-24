#!/usr/bin/env python3
"""天枢 Nexus · 统一移动端适配层（原型）

设计原则：
- 只做轻量适配：把 Hermes（API Server 8642）与 DSH（mobile-remote 手机接口）
  归一成同一套 JSON / SSE，不重复实现智能体、不建第二套记忆。
- 所有上游凭据只在服务端读取，永不进入前端。
- 每个适配器独立降级：一个上游故障只影响对应智能体。
"""
from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import json
import logging
import os
import re
import secrets
import sqlite3
import time
from datetime import datetime, timezone
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, AsyncIterator
from urllib.parse import quote

import httpx
from fastapi import Depends, FastAPI, Request, Response
from fastapi.responses import FileResponse, JSONResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles

# ---------------------------------------------------------------------------
# 路径与凭据（服务端持有）
# ---------------------------------------------------------------------------
ROOT = Path(__file__).resolve().parent
STATIC = ROOT / "static"
STATE = Path(os.environ.get("NEXUS_STATE_DIR", str(ROOT / ".state")))
STATE.mkdir(parents=True, exist_ok=True)
os.chmod(STATE, 0o700)

DSH_HOME = Path("/opt/data/.dsh")
DSH_BASE = os.environ.get("NEXUS_DSH_BASE", "http://127.0.0.1:3080").rstrip("/")
HERMES_BASE = os.environ.get("NEXUS_HERMES_BASE", "http://127.0.0.1:8642").rstrip("/")
SSH_DASH = "/opt/data/.ssh/id_vault"
SSH_SERVER = "root@120.53.91.20"
NEXUS_PASS_FILE = Path(os.environ.get("NEXUS_PASS_FILE", "/opt/data/.nexus_pass"))
DSH_TOKEN_FILE = DSH_HOME / "mobile-remote" / "auth-token"
DSH_RPC_ENABLED = os.environ.get("NEXUS_DSH_RPC", "1").strip().lower() not in ("0", "false", "off", "no")
DSH_RPC_LAUNCH_LOG = Path(os.environ.get("NEXUS_DSH_RPC_LAUNCH_LOG", "/opt/data/cache/dsh-web.log"))
HERMES_ENV_FILE = Path("/opt/data/.env")
SECRET_FILE = STATE / "secret"
ALERTS_FILE = STATE / "alerts.json"
READ_FILE = STATE / "read.json"
HEALTH_FILE = STATE / "health.json"

COOKIE = "nexus_session"
COOKIE_AGE = 30 * 24 * 3600
PROTECTED_DOCS = ("/dsh", "/hermes")


def _read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8").strip()
    except Exception:
        return ""


def _load_secret() -> str:
    if SECRET_FILE.exists():
        return _read_text(SECRET_FILE)
    s = secrets.token_hex(32)
    SECRET_FILE.write_text(s)
    os.chmod(SECRET_FILE, 0o600)
    return s


def _ensure_password() -> str:
    if NEXUS_PASS_FILE.exists():
        return _read_text(NEXUS_PASS_FILE)
    pw = secrets.token_urlsafe(12)
    NEXUS_PASS_FILE.write_text(pw + "\n")
    os.chmod(NEXUS_PASS_FILE, 0o600)
    return pw


def _hermes_key() -> str:
    env = os.environ.get("HERMES_API_SERVER_KEY") or os.environ.get("API_SERVER_KEY")
    if env:
        return env.strip()
    for line in _read_text(HERMES_ENV_FILE).splitlines():
        if line.startswith("API_SERVER_KEY="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    return ""


SECRET = _load_secret()
PASSWORD = _ensure_password()
DSH_TOKEN = _read_text(DSH_TOKEN_FILE)
HERMES_KEY = _hermes_key()

DSH_HEADERS = {"x-mobile-token": DSH_TOKEN}
DSH_RPC_LOG = logging.getLogger("nexus.dsh_rpc")
try:
    from adapters.dsh_rpc import DshFollow, DshRpcClient, DshRpcError, translate_follow_frame
    _DSH_RPC_IMPORT_ERR = ""
except Exception as _exc:  # noqa: BLE001
    try:
        from prototype.adapters.dsh_rpc import DshFollow, DshRpcClient, DshRpcError, translate_follow_frame
        _DSH_RPC_IMPORT_ERR = ""
    except Exception as _exc2:  # noqa: BLE001
        DshFollow = DshRpcClient = DshRpcError = None  # type: ignore[assignment]
        translate_follow_frame = None  # type: ignore[assignment]
        _DSH_RPC_IMPORT_ERR = f"{type(_exc2).__name__}: {_exc2}"[:200]
HERMES_HEADERS = {"Authorization": f"Bearer {HERMES_KEY}"} if HERMES_KEY else {}

CLIENT = httpx.AsyncClient(
    timeout=httpx.Timeout(20.0, connect=4.0),
    limits=httpx.Limits(max_connections=40, max_keepalive_connections=10),
    trust_env=False,
)
SSE_CLIENT = httpx.AsyncClient(timeout=httpx.Timeout(None, connect=8.0), trust_env=False)

AGENT_META = {
    "hermes": {"name": "Hermes", "role": "主助理", "color": "#ffb454", "can_chat": True},
    "dsh": {"name": "DSH", "role": "工程执行体", "color": "#5eead4", "can_chat": True},
    "codex": {"name": "Codex", "role": "代码智能体", "color": "#a78bfa", "can_chat": False},
    "ops": {"name": "运维", "role": "系统守护", "color": "#7dd3fc", "can_chat": False},
}

# 运行态（内存）
_health_state: dict[str, bool] = {}
_active_runs: dict[str, str] = {}
_device_cache: dict[str, Any] = {"at": 0.0, "data": None}
_host_cache: dict[str, Any] = {"at": 0.0, "data": None}
_task_cache: dict[str, Any] = {"at": 0.0, "data": None}
_login_fail: dict[str, tuple[int, float]] = {}

# v0.2 状态与缓存
AUDIT_FILE = STATE / "audit.jsonl"
TASK_JOURNAL = STATE / "task_journal.jsonl"
ELEVATED: dict[str, float] = {}
_journal_seen: dict[str, str] = {}
_cert_cache: dict[str, Any] = {"at": 0.0, "data": None}
_aiops_cache: dict[str, Any] = {"at": 0.0, "data": None}
_voice_cache: dict[str, Any] = {"at": 0.0, "data": None}
_project_cache: dict[str, Any] = {"at": 0.0, "data": None}
WORKSPACE = Path("/opt/data/workspace")


# ---------------------------------------------------------------------------
# 通用工具
# ---------------------------------------------------------------------------
def _now_ms() -> int:
    return int(time.time() * 1000)


def _sse(obj: dict[str, Any]) -> str:
    return "data: " + json.dumps(obj, ensure_ascii=False) + "\n\n"


def _load_json(path: Path, default: Any) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return default


def _save_json(path: Path, data: Any) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


def _text_of_content(content: Any) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        out = []
        for part in content:
            if isinstance(part, str):
                out.append(part)
            elif isinstance(part, dict):
                if part.get("type") in ("text", "input_text", "output_text"):
                    out.append(str(part.get("text") or ""))
                elif part.get("type") in ("image", "image_url", "input_image"):
                    out.append("［图片］")
        return "".join(out)
    if isinstance(content, dict):
        return str(content.get("text") or content.get("content") or "")
    return "" if content is None else str(content)


async def run_cmd(argv: list[str], timeout: float = 8.0) -> tuple[int, str, str]:
    try:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            stdin=asyncio.subprocess.DEVNULL,
        )
        out, err = await asyncio.wait_for(proc.communicate(), timeout)
        return proc.returncode or 0, out.decode("utf-8", "replace"), err.decode("utf-8", "replace")
    except asyncio.TimeoutError:
        try:
            proc.kill()
        except Exception:
            pass
        return 124, "", "timeout"
    except Exception as exc:  # noqa: BLE001
        return 1, "", f"{type(exc).__name__}: {exc}"


def ssh_server(cmd: str, timeout: float = 8.0):
    return run_cmd(
        ["ssh", "-i", SSH_DASH, "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
         "-o", "StrictHostKeyChecking=accept-new", SSH_SERVER, cmd],
        timeout,
    )


def ssh_mac(cmd: str, timeout: float = 8.0):
    return run_cmd(
        ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "mac", cmd],
        timeout,
    )


# ---------------------------------------------------------------------------
# 鉴权
# ---------------------------------------------------------------------------
def _sign(exp: int) -> str:
    mac = hmac.new(SECRET.encode(), f"nexus:{exp}".encode(), hashlib.sha256).hexdigest()
    return f"{exp}.{mac}"


def _verify(cookie: str | None) -> bool:
    if not cookie or "." not in cookie:
        return False
    exp_s, mac = cookie.split(".", 1)
    try:
        exp = int(exp_s)
    except ValueError:
        return False
    if exp < time.time():
        return False
    expected = hmac.new(SECRET.encode(), f"nexus:{exp}".encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(mac, expected)


def _password_ok(given: str) -> bool:
    return hmac.compare_digest(given.encode(), PASSWORD.encode())


async def require_auth(request: Request) -> None:
    if not _verify(request.cookies.get(COOKIE)):
        raise _unauthorized()


class _Unauthorized(Exception):
    pass


def _unauthorized():
    from fastapi import HTTPException

    return HTTPException(status_code=401, detail="未登录或登录已过期")


def _origin_ok(request: Request) -> bool:
    origin = request.headers.get("origin")
    if not origin:
        return True
    host = request.headers.get("host", "")
    return origin.split("://", 1)[-1] == host


# ---------------------------------------------------------------------------
# v0.2 新增：安全策略 / 设备注册 / 证书 / 太医 AIOps / 语音 / 工程档案
# ---------------------------------------------------------------------------
def _client_ip(request: Request) -> str:
    xff = request.headers.get("x-forwarded-for", "")
    if xff:
        return xff.split(",")[0].strip()[:64]
    return request.client.host if request.client else "?"


def _audit(event: str, detail: str = "", request: Request | None = None) -> None:
    try:
        rec = {"ts": _now_ms(), "event": event, "detail": detail[:500], "ip": _client_ip(request) if request else None}
        with open(AUDIT_FILE, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        if AUDIT_FILE.exists():
            os.chmod(AUDIT_FILE, 0o600)
    except Exception:
        pass


def _read_audit(limit: int = 30) -> list[dict[str, Any]]:
    try:
        lines = AUDIT_FILE.read_text(encoding="utf-8").splitlines()[-max(1, min(limit, 200)):]
        return [json.loads(x) for x in lines if x.strip()]
    except Exception:
        return []


def _csrf_for(cookie_value: str) -> str:
    return hmac.new(SECRET.encode(), f"csrf:{cookie_value}".encode(), hashlib.sha256).hexdigest()


def _session_key(request: Request) -> str:
    c = request.cookies.get(COOKIE) or ""
    return hashlib.sha256(c.encode()).hexdigest()[:24]


def _is_https(request: Request) -> bool:
    return request.headers.get("x-forwarded-proto", "").strip().lower() == "https"


def _grant_elevation(request: Request, seconds: int = 600) -> int:
    exp = time.time() + seconds
    ELEVATED[_session_key(request)] = exp
    return int(seconds)


def _elevated_remaining(request: Request) -> int:
    exp = ELEVATED.get(_session_key(request), 0.0)
    if exp and exp > time.time():
        return int(exp - time.time())
    ELEVATED.pop(_session_key(request), None)
    return 0


def _require_elevated(request: Request):
    if _elevated_remaining(request) <= 0:
        return JSONResponse({"error": "elevation_required", "detail": "此操作属于高风险，需要先通过口令解锁敏感权限"}, status_code=403)
    return None


# ---- 设备探针（v0.2：纠正 Zero 判断，加入 C152；严格区分状态）----
async def _probe_c152() -> dict[str, Any]:
    rc, out, err = await ssh_server("systemctl is-active c152-bridge 2>/dev/null; echo ---; curl -sk -m 4 -o /dev/null -w '%{http_code}' https://172.17.0.1/healthz 2>/dev/null", timeout=8.0)
    lines = [x.strip() for x in (out or "").splitlines() if x.strip()]
    active = bool(lines and lines[0] == "active")
    health = lines[-1] if lines else ""
    return {
        "online": active and health == "200",
        "state": "online" if (active and health == "200") else ("fault" if active else "offline"),
        "service": lines[0] if lines else "unknown", "internal_health_http": health,
        "summary": "C152 对讲机桥接服务在线（设备端连接未单独验证）" if active else "C152 桥接服务未运行",
        "source": "systemd c152-bridge + 内部 443 健康检查",
    }


async def _probe_certs(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_cert_cache, 60):
        return _cert_cache["data"]
    rc, out, err = await ssh_server("cat /var/lib/nexus-cert/status.json 2>/dev/null; echo; echo __T__; systemctl is-active nexus-cert-maintain.timer 2>/dev/null", timeout=8.0)
    data: dict[str, Any] = {"ok": False, "error": "无法读取证书状态", "certs": []}
    if rc == 0 and out:
        main, _, tail = out.partition("__T__")
        try:
            raw = json.loads(main.strip().splitlines()[0]) if main.strip() else {}
            for c in raw.get("certs", []):
                item = dict(c)
                na = c.get("not_after")
                if na:
                    try:
                        dt = datetime.strptime(na, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=timezone.utc)
                        item["days_left"] = round((dt.timestamp() - time.time()) / 86400, 1)
                        item["not_after_ts"] = int(dt.timestamp() * 1000)
                    except Exception:
                        pass
                data["certs"].append(item)
            data.update({"ok": bool(raw.get("ok")), "checked_at": raw.get("checked_at"), "errors": raw.get("errors", ""),
                         "timer": tail.strip() if tail else "", "source": "/var/lib/nexus-cert/status.json（宿主机）"})
        except Exception as exc:
            data["error"] = f"证书状态解析失败: {str(exc)[:80]}"
    else:
        data["error"] = (err or "SSH 不可达")[:120]
    data["fetched_at"] = _now_ms()
    _cert_cache.update(at=time.time(), data=data)
    return data


def _read_aiops_sync() -> dict[str, Any]:
    db = "/opt/data/pv-extra/taiyi/db/taiyi.db"
    if not Path(db).exists():
        return {"ok": False, "error": "太医数据库不可读（/opt/data/pv-extra/taiyi/db/taiyi.db 不存在）"}
    try:
        con = sqlite3.connect(f"file:{db}?mode=ro&immutable=1", uri=True, timeout=2)
        con.row_factory = sqlite3.Row

        def q(sql: str, args: tuple = ()) -> list[dict[str, Any]]:
            return [dict(r) for r in con.execute(sql, args).fetchall()]

        hb = q("select ts, payload from heartbeat order by ts desc limit 1")
        heartbeat = None
        if hb:
            try:
                payload = json.loads(hb[0].get("payload") or "{}")
            except Exception:
                payload = {}
            heartbeat = {"ts": hb[0].get("ts"), "status": payload.get("status"), "open_incidents": payload.get("open_incidents"),
                         "host": payload.get("host"), "local": payload.get("local")}
        open_inc = q("select id,title,severity,status,root_cause,first_seen,last_seen,operator_status,origin,incident_type from incidents where status!='resolved' order by last_seen desc limit 10")
        recent_inc = q("select id,title,severity,status,root_cause,resolution,first_seen,last_seen,resolved_at from incidents order by last_seen desc limit 8")
        repairs = q("select id,incident_id,action_id,status,ts,detail,rollback_status from actions order by ts desc limit 8")
        workflows = q("select name,status,blocked_reason,next_action,updated_at from workflows order by updated_at desc")
        devices = q("select id,name,kind,authorized,last_seen from devices order by last_seen desc")
        token_daily = q("select day,sum(calls) as calls,sum(input_tokens) as input_tokens,sum(output_tokens) as output_tokens,sum(cache_read_tokens) as cache_read_tokens,sum(cost_amount) as cost_amount,cost_currency,cost_status from token_daily group by day order by day desc limit 7")
        failed_jobs = q("select job,status,started_at,error from job_runs where status!='success' order by started_at desc limit 6")
        interventions = q("select version,workflow,description,commit_ref,approved_by,rollback,created_at from interventions order by created_at desc limit 5")
        alerts = q("select ts,kind,status,message,channel from alerts order by ts desc limit 6")
        con.close()
        return {
            "ok": True, "heartbeat": heartbeat, "open_incidents": open_inc, "recent_incidents": recent_inc,
            "repairs": repairs, "workflows": workflows, "devices": devices, "token_daily": token_daily,
            "failed_jobs": failed_jobs, "interventions": interventions, "alerts": alerts,
            "pending_approvals": [w for w in workflows if w.get("status") == "blocked"],
            "source": "太医 AIOps /opt/taiyi-data/db/taiyi.db（只读）", "version": "1.2.3", "fetched_at": _now_ms(),
        }
    except Exception as exc:
        return {"ok": False, "error": f"太医数据读取失败：{type(exc).__name__}: {str(exc)[:120]}"}


async def _probe_aiops(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_aiops_cache, 20):
        return _aiops_cache["data"]
    data = await asyncio.to_thread(_read_aiops_sync)
    _aiops_cache.update(at=time.time(), data=data)
    return data


async def _probe_voice(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_voice_cache, 30):
        return _voice_cache["data"]
    stt = None
    try:
        r = await CLIENT.get("http://127.0.0.1:8097/health", timeout=4.0)
        if r.status_code == 200:
            stt = r.json()
    except Exception:
        stt = None
    rc, out, err = await ssh_server("systemctl is-active jarvis-voice-helper voicebox 2>/dev/null | tr '\\n' ' '", timeout=8.0)
    svc = (out or "").strip().split()
    relay_rc, relay_out, _ = await run_cmd(["pgrep", "-af", "voice_relay.py"], timeout=4.0)
    data = {
        "ok": stt is not None,
        "services": [
            {"name": "本地转写（faster-whisper）", "status": "online" if stt else "offline",
             "detail": (f"模型 {stt.get('model')} · {'忙碌' if stt.get('busy') else '空闲'} · 已运行 {stt.get('uptime_s')}s" if stt else "健康检查失败")},
            {"name": "Jarvis 语音助手（宿主机）", "status": "online" if (len(svc) > 0 and svc[0] == "active") else "offline",
             "detail": "jarvis-voice-helper：%s" % (svc[0] if len(svc) > 0 else "未知")},
            {"name": "voicebox 对讲中继（宿主机）", "status": "online" if (len(svc) > 1 and svc[1] == "active") else "offline",
             "detail": "voicebox：%s" % (svc[1] if len(svc) > 1 else "未知")},
            {"name": "容器 voice_relay", "status": "online" if relay_rc == 0 else "offline",
             "detail": (relay_out.strip().splitlines()[0][:90] if relay_rc == 0 and relay_out.strip() else "未运行")},
        ],
        "realtime": {"enabled": False, "protocol_reserved": True,
                     "note": "语音会话与工具调用解耦的协议已预留；实时语音会话（打断/连续对话/全双工）尚未启用，不伪造可用"},
        "source": "本机 8097 健康检查 + 宿主机 systemd + 容器进程", "fetched_at": _now_ms(),
    }
    _voice_cache.update(at=time.time(), data=data)
    return data


def _record_task_journal(data: dict[str, Any]) -> None:
    for t in data.get("active") or []:
        key = f"{t.get('agent')}:{t.get('id')}"
        snap = {
            "title": t.get("title"), "status": t.get("status"), "stage": t.get("stage"),
            "updated_at": t.get("updated_at"), "detail": t.get("detail"),
            "jobs": len(t.get("jobs") or []),
            "todos": (sum(1 for x in (t.get("todos") or []) if isinstance(x, dict) and x.get("status") == "completed"), len(t.get("todos") or [])),
        }
        sig = json.dumps(snap, sort_keys=True, ensure_ascii=False)
        if _journal_seen.get(key) == sig:
            continue
        _journal_seen[key] = sig
        try:
            if TASK_JOURNAL.exists() and TASK_JOURNAL.stat().st_size > 2_000_000:
                TASK_JOURNAL.replace(TASK_JOURNAL.with_suffix(".jsonl.1"))
            rec = {"ts": _now_ms(), "agent": t.get("agent"), "id": t.get("id"), **snap}
            with open(TASK_JOURNAL, "a", encoding="utf-8") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            os.chmod(TASK_JOURNAL, 0o600)
        except Exception:
            pass


# ---- v0.3 实时任务事件总线（SQLite 持久化 + SSE 回放/续接）----
def _events_conn():
    con = sqlite3.connect(EVENTS_DB, timeout=5)
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("""CREATE TABLE IF NOT EXISTS task_events (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        ts INTEGER NOT NULL,
        type TEXT NOT NULL,
        agent TEXT NOT NULL,
        task_id TEXT NOT NULL,
        data TEXT NOT NULL
    )""")
    con.execute("CREATE INDEX IF NOT EXISTS idx_events_ts ON task_events(ts)")
    return con


def _init_events_db() -> None:
    try:
        con = _events_conn(); con.commit(); con.close()
    except Exception:
        pass


def _insert_event_sync(etype: str, agent: str, task_id: str, data: dict[str, Any]) -> int:
    global _event_inserts
    con = _events_conn()
    cur = con.execute("INSERT INTO task_events(ts,type,agent,task_id,data) VALUES(?,?,?,?,?)",
                      (_now_ms(), etype, agent, task_id, json.dumps(data, ensure_ascii=False)))
    seq = int(cur.lastrowid)
    _event_inserts += 1
    if _event_inserts % 100 == 0:
        con.execute("DELETE FROM task_events WHERE seq <= (SELECT MAX(seq) - 5000 FROM task_events)")
    con.commit(); con.close()
    return seq


async def _emit_event(etype: str, agent: str, task_id: str, data: dict[str, Any]) -> dict[str, Any] | None:
    try:
        seq = await asyncio.to_thread(_insert_event_sync, etype, agent, task_id, data)
    except Exception:
        return None
    ev = {"seq": seq, "ts": _now_ms(), "type": etype, "agent": agent, "task_id": task_id, "data": data}
    for q in list(EVENT_SUBS):
        try:
            q.put_nowait(ev)
        except Exception:
            pass
    return ev


def _query_events_sync(after: int, max_seq: int, agent: str | None, task_id: str | None, limit: int = 1000) -> list[dict[str, Any]]:
    con = _events_conn()
    sql = "SELECT seq,ts,type,agent,task_id,data FROM task_events WHERE seq > ? AND seq <= ?"
    args: list[Any] = [after, max_seq]
    if agent:
        sql += " AND agent = ?"; args.append(agent)
    if task_id:
        sql += " AND task_id = ?"; args.append(task_id)
    sql += " ORDER BY seq ASC LIMIT ?"; args.append(limit)
    rows = con.execute(sql, args).fetchall(); con.close()
    out = []
    for seq, ts, etype, ag, tid, data in rows:
        try:
            d = json.loads(data)
        except Exception:
            d = {}
        out.append({"seq": seq, "ts": ts, "type": etype, "agent": ag, "task_id": tid, "data": d})
    return out


def _max_event_seq_sync() -> int:
    try:
        con = _events_conn(); r = con.execute("SELECT COALESCE(MAX(seq),0) FROM task_events").fetchone(); con.close()
        return int(r[0] or 0)
    except Exception:
        return 0


async def _watch_dsh_events(tid: str, key: str) -> None:
    """轮询 DSH 会话真实历史事件，转为统一任务事件（工具/阶段/交付物）。"""
    try:
        if key not in _dsh_cursor:
            base, err = await dsh_get("/m/api/history", {"sessionId": tid, "limit": 1}, timeout=6.0)
            if err:
                return
            _dsh_cursor[key] = int((base or {}).get("after") or 0)
            return
        after = _dsh_cursor[key]
        data, err = await dsh_get("/m/api/history", {"sessionId": tid, "after": after, "limit": 100}, timeout=6.0)
        if err:
            return
        events = data.get("events") or []
        for ev in events:
            seq = int(ev.get("seq") or 0)
            if seq <= after:
                continue
            after = seq
            et = ev.get("type"); d = ev.get("data") or {}
            if et == "tool/call":
                await _emit_event("task.tool", "dsh", tid, {"phase": "started", "name": d.get("name") or d.get("toolName") or "工具",
                                                           "call_id": d.get("callId") or d.get("toolCallId") or d.get("id"), "seq": seq})
            elif et == "tool/result":
                await _emit_event("task.tool", "dsh", tid, {"phase": "completed", "name": d.get("name") or d.get("toolName") or "工具",
                                                           "call_id": d.get("callId") or d.get("toolCallId") or d.get("id"), "seq": seq,
                                                           "is_error": bool(d.get("isError") or d.get("error"))})
            elif et == "turn/start":
                await _emit_event("task.stage", "dsh", tid, {"stage": f"第 {d.get('turn', '?')} 轮执行中", "turn": d.get("turn"), "started_at": _now_ms()})
            elif et == "assistant/message":
                text = d.get("text") or ""
                if text:
                    _dsh_last_msg[key] = text[:4000]
            elif et == "turn/end":
                reason = (d.get("reason") or {}).get("kind") if isinstance(d.get("reason"), dict) else str(d.get("reason") or "")
                _dsh_turn_reason[key] = reason or ""
                await _emit_event("task.stage", "dsh", tid, {"stage": "本轮结束" + (f" · {reason}" if reason else ""), "reason": reason})
                if _dsh_last_msg.get(key):
                    await _emit_event("task.deliverable", "dsh", tid, {"name": "回复", "text": _dsh_last_msg[key], "source": "assistant/message"})
                    _dsh_last_msg.pop(key, None)
        _dsh_cursor[key] = after
    except Exception:
        pass


async def _task_event_watcher() -> None:
    """后台真实任务事件巡检：创建/阶段/取消/完成/失败；DSH 额外轮询历史事件。"""
    _init_events_db()
    while True:
        try:
            data = await _build_tasks()
            active = {f"{t['agent']}:{t['id']}": t for t in (data.get("active") or [])}
            for key, t in active.items():
                agent, tid = key.split(":", 1)
                snap = {"title": t.get("title"), "stage": t.get("stage"), "status": t.get("status"),
                        "detail": t.get("detail"), "updated_at": t.get("updated_at"), "tool_count": t.get("tool_count")}
                prev = _last_task_snap.get(key)
                if prev is None:
                    await _emit_event("task.created", agent, tid, {"title": t.get("title"), "stage": t.get("stage"),
                                                                    "status": t.get("status"), "detail": t.get("detail"),
                                                                    "started_at": t.get("started_at"), "updated_at": t.get("updated_at")})
                elif prev.get("stage") != snap["stage"] or prev.get("status") != snap["status"]:
                    await _emit_event("task.stage", agent, tid, {"stage": snap["stage"], "previous_stage": prev.get("stage"),
                                                                  "status": snap["status"], "detail": snap.get("detail")})
                if agent == "dsh":
                    await _watch_dsh_events(tid, key)
                _last_task_snap[key] = snap
            for key, prev in list(_last_task_snap.items()):
                if key in active:
                    continue
                agent, tid = key.split(":", 1)
                if key in _cancel_requested:
                    _cancel_requested.discard(key)
                else:
                    reason = _dsh_turn_reason.get(key, "") if agent == "dsh" else ""
                    if agent == "dsh" and reason and reason not in ("completed",):
                        await _emit_event("task.failed", agent, tid, {"title": prev.get("title"), "reason": reason, "evidence": "DSH turn/end"})
                    else:
                        await _emit_event("task.completed", agent, tid, {"title": prev.get("title"), "stage": prev.get("stage"), "evidence": "任务离开运行列表"})
                _last_task_snap.pop(key, None)
                _dsh_cursor.pop(key, None)
                _dsh_last_msg.pop(key, None)
                _dsh_turn_reason.pop(key, None)
        except asyncio.CancelledError:
            raise
        except Exception:
            pass
        await asyncio.sleep(8)


# ---- 工程档案中心（只读既有知识库，不复制、不建新库）----
PROJECT_INDEX = Path("/opt/data/workspace/PROJECT_INDEX.md")
EVENTS_DB = STATE / "events.db"
RELEASES_DIR = Path("/opt/data/nexus/releases")
RELEASES_DIR.mkdir(parents=True, exist_ok=True)
EVENT_SUBS: set[asyncio.Queue] = set()
_event_lock = asyncio.Lock()
_last_task_snap: dict[str, dict[str, Any]] = {}
_cancel_requested: set[str] = set()
_dsh_cursor: dict[str, int] = {}
_dsh_last_msg: dict[str, str] = {}
_dsh_turn_reason: dict[str, str] = {}
_event_inserts = 0


def _project_dirs() -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    try:
        text = PROJECT_INDEX.read_text(encoding="utf-8")
    except Exception:
        return out
    for line in text.splitlines():
        if not line.startswith("|"):
            continue
        cols = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cols) < 6:
            continue
        m = re.search(r"PROJ-\d{4}-\d{3}", cols[0])
        if not m:
            continue
        pid = m.group(0)
        d = cols[4].strip().strip("`")
        out.append({"id": pid, "name": cols[1].replace("**", "").strip(), "indexed_status": cols[2].replace("**", "").strip(),
                    "priority": cols[3].replace("**", "").strip(), "dir": d, "updated": cols[5].strip()})
    return out


def _frontmatter(path: Path) -> dict[str, Any]:
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")[:6000]
    except Exception:
        return {}
    if not text.startswith("---"):
        return {}
    parts = text.split("---", 2)
    if len(parts) < 3:
        return {}
    meta: dict[str, Any] = {}
    for line in parts[1].splitlines():
        if ":" in line and not line.startswith(" ") and not line.startswith("-"):
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip().strip('"').strip("'")
    return meta


async def _build_projects(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_project_cache, 45):
        return _project_cache["data"]
    rows = await asyncio.to_thread(_project_dirs)
    sem = asyncio.Semaphore(4)

    async def one(row: dict[str, Any]) -> dict[str, Any]:
        path = (WORKSPACE / row["dir"]).resolve()
        item = dict(row)
        pm = path / "PROJECT.md"
        fm = _frontmatter(pm) if pm.exists() else {}
        item.update({
            "title": fm.get("title") or row["name"], "status": fm.get("status") or row["indexed_status"],
            "priority": fm.get("priority") or row["priority"], "updated": fm.get("updated") or row.get("updated"),
            "exists": path.exists(), "has_project_md": pm.exists(), "repo": fm.get("repo") or "",
        })
        async with sem:
            rel = row["dir"]
            rc, out, _ = await run_cmd(["git", "-C", str(WORKSPACE), "log", "-1", "--format=%h|%cI|%s", "--", rel], timeout=6.0)
        if rc == 0 and out.strip():
            parts = out.strip().split("|", 2)
            item["last_commit"] = {"hash": parts[0], "at": parts[1] if len(parts) > 1 else "", "subject": parts[2] if len(parts) > 2 else ""}
        else:
            item["last_commit"] = None
        return item

    items = await asyncio.gather(*[one(r) for r in rows])
    items = [x for x in items if x.get("exists")]
    items.sort(key=lambda x: (x.get("updated") or "", x.get("id") or ""), reverse=True)
    data = {"projects": items, "source": f"{PROJECT_INDEX} + PROJECT.md + git log（只读）", "fetched_at": _now_ms()}
    _project_cache.update(at=time.time(), data=data)
    return data


async def _project_detail(pid: str) -> dict[str, Any]:
    rows = [r for r in await asyncio.to_thread(_project_dirs) if r["id"] == pid]
    if not rows:
        return {"error": "not_found"}
    row = rows[0]
    path = (WORKSPACE / row["dir"]).resolve()
    item = dict(row)
    pm = path / "PROJECT.md"
    fm = _frontmatter(pm) if pm.exists() else {}
    item.update({"title": fm.get("title") or row["name"], "status": fm.get("status") or row["indexed_status"],
                 "priority": fm.get("priority") or row["priority"], "updated": fm.get("updated") or row.get("updated")})
    md = ""
    if pm.exists():
        try:
            md = pm.read_text(encoding="utf-8", errors="ignore")[:24000]
        except Exception:
            md = ""
    rc, out, _ = await run_cmd(["git", "-C", str(WORKSPACE), "log", "-1", "--format=%h|%cI|%s", "--", row["dir"]], timeout=6.0)
    item["last_commit"] = None
    if rc == 0 and out.strip():
        parts = out.strip().split("|", 2)
        item["last_commit"] = {"hash": parts[0], "at": parts[1] if len(parts) > 1 else "", "subject": parts[2] if len(parts) > 2 else ""}
    keywords = [pid, row["name"]]
    tokens = [t for t in re.split(r"[\s/·、（）()\-_]+", row["name"]) if len(t) >= 2][:4]
    keywords += tokens
    kw = [k.lower() for k in keywords if k]

    def hit(text: str) -> bool:
        t = (text or "").lower()
        return any(k in t for k in kw)

    h_sess, _ = await _hermes_sessions(40)
    d_sess, _ = await _dsh_sessions(80)
    related = []
    for s in (h_sess + d_sess):
        if hit(s.get("title") or "") or hit(s.get("preview") or ""):
            related.append({"agent": s["agent"], "id": s["id"], "title": s.get("title"), "live": s.get("live"),
                            "updated_at": s.get("updated_at")})
    related.sort(key=lambda x: x.get("updated_at") or 0, reverse=True)
    tasks = await _tasks_cached()
    related_tasks = [t for t in (tasks.get("active") or []) + (tasks.get("scheduled") or []) if hit(t.get("title") or "")]
    return {"project": item, "project_md": md, "related_sessions": related[:12], "related_tasks": related_tasks[:10],
            "source": "workspace 只读", "fetched_at": _now_ms()}



# ---------------------------------------------------------------------------
# 上游访问：DSH
# ---------------------------------------------------------------------------
async def dsh_get(path: str, params: dict[str, Any] | None = None, timeout: float = 12.0):
    if not DSH_TOKEN:
        return None, "DSH 手机口令文件缺失"
    try:
        r = await CLIENT.get(f"{DSH_BASE}{path}", params=params, headers=DSH_HEADERS, timeout=timeout)
        if r.status_code >= 400:
            return None, f"DSH HTTP {r.status_code}"
        return r.json(), None
    except Exception as exc:  # noqa: BLE001
        return None, f"DSH 不可达：{type(exc).__name__}"


async def dsh_post(path: str, body: dict[str, Any], timeout: float = 20.0):
    if not DSH_TOKEN:
        return None, "DSH 手机口令文件缺失"
    try:
        r = await CLIENT.post(f"{DSH_BASE}{path}", json=body, headers=DSH_HEADERS, timeout=timeout)
        try:
            data = r.json()
        except Exception:
            data = {}
        if r.status_code >= 400:
            return None, data.get("detail") or data.get("error") or f"DSH HTTP {r.status_code}"
        if data.get("ok") is False:
            return None, data.get("detail") or data.get("error") or "DSH 请求失败"
        return data, None
    except Exception as exc:  # noqa: BLE001
        return None, f"DSH 不可达：{type(exc).__name__}"


# ---------------------------------------------------------------------------
# 上游访问：Hermes
# ---------------------------------------------------------------------------
async def hermes_get(path: str, params: dict[str, Any] | None = None, timeout: float = 12.0, auth: bool = True):
    if auth and not HERMES_KEY:
        return None, "Hermes API_SERVER_KEY 缺失"
    try:
        r = await CLIENT.get(
            f"{HERMES_BASE}{path}",
            params=params,
            headers=HERMES_HEADERS if auth else {},
            timeout=timeout,
        )
        if r.status_code >= 400:
            return None, f"Hermes HTTP {r.status_code}"
        return r.json(), None
    except Exception as exc:  # noqa: BLE001
        return None, f"Hermes 不可达：{type(exc).__name__}"


async def hermes_post(path: str, body: dict[str, Any], timeout: float = 20.0):
    if not HERMES_KEY:
        return None, "Hermes API_SERVER_KEY 缺失"
    try:
        r = await CLIENT.post(f"{HERMES_BASE}{path}", json=body, headers=HERMES_HEADERS, timeout=timeout)
        try:
            data = r.json()
        except Exception:
            data = {}
        if r.status_code >= 400:
            return None, data.get("error", {}).get("message") if isinstance(data.get("error"), dict) else (data.get("detail") or f"Hermes HTTP {r.status_code}")
        return data, None
    except Exception as exc:  # noqa: BLE001
        return None, f"Hermes 不可达：{type(exc).__name__}"


# ---------------------------------------------------------------------------
# 投影：Hermes / DSH -> 统一消息
# ---------------------------------------------------------------------------
def project_hermes_messages(rows: list[dict[str, Any]]) -> tuple[list[dict], list[dict]]:
    msgs: list[dict] = []
    acts: list[dict] = []
    for row in rows or []:
        role = row.get("role")
        if role == "session_meta" or role == "system":
            continue
        ts = row.get("timestamp") or row.get("created_at")
        try:
            ts_ms = int(float(ts) * 1000) if ts and float(ts) < 1e12 else int(float(ts or 0))
        except Exception:
            ts_ms = 0
        if role == "user":
            text = _text_of_content(row.get("content"))
            if text.strip():
                msgs.append({"id": str(row.get("id", "")), "role": "user", "text": text, "ts": ts_ms})
        elif role == "assistant":
            text = _text_of_content(row.get("content"))
            if text.strip():
                msgs.append({"id": str(row.get("id", "")), "role": "assistant", "text": text, "ts": ts_ms})
            tcs = row.get("tool_calls")
            if isinstance(tcs, str):
                try:
                    tcs = json.loads(tcs.replace("'", '"'))
                except Exception:
                    tcs = None
            for tc in tcs or []:
                fn = (tc or {}).get("function") or {}
                acts.append({"type": "tool/call", "name": fn.get("name") or "tool", "ts": ts_ms, "detail": ""})
        elif role == "tool":
            acts.append({"type": "tool/result", "name": str(row.get("name") or row.get("tool_name") or "tool"), "ts": ts_ms, "detail": _text_of_content(row.get("content"))[:400]})
    msgs.sort(key=lambda m: m.get("ts") or 0)
    return msgs[-120:], acts[-80:]


def _dsh_user_is_real(data: dict[str, Any]) -> bool:
    text = str(data.get("text") or "")
    if data.get("sourceKind") not in (None, "user"):
        return False
    if text.startswith("<system-reminder>") or text.startswith("Time sampled while preparing") or text.startswith("A skill is a reusable set"):
        return False
    return True


def project_dsh_events(events: list[dict[str, Any]]) -> tuple[list[dict], list[dict], list[dict]]:
    msgs: list[dict] = []
    acts: list[dict] = []
    timeline: list[dict] = []
    for ev in events or []:
        etype = ev.get("type") or ""
        data = ev.get("data") or {}
        seq = ev.get("seq")
        ts = ev.get("time")
        if etype == "user/message":
            if _dsh_user_is_real(data):
                msgs.append({"id": data.get("messageId") or f"e{seq}", "role": "user", "text": data.get("text", ""), "ts": ts})
                timeline.append({"seq": seq, "type": "user", "label": "收到指令", "text": str(data.get("text", ""))[:300], "ts": ts})
        elif etype == "assistant/message":
            text = data.get("text", "")
            if text:
                msgs.append({"id": data.get("messageId") or f"e{seq}", "role": "assistant", "text": text, "ts": ts})
                timeline.append({"seq": seq, "type": "assistant", "label": "回复", "text": text[:300], "ts": ts})
            # 工具调用可能出现在消息块里
            for block in (data.get("blocks") or data.get("content") or []) if isinstance(data.get("blocks") or data.get("content"), list) else []:
                if isinstance(block, dict) and block.get("type") == "tool-call":
                    acts.append({"type": "tool/call", "name": block.get("name") or "tool", "ts": ts, "seq": seq, "detail": ""})
        elif etype in ("tool/call", "tool/call/started"):
            name = data.get("name") or data.get("toolName") or data.get("tool") or "工具"
            acts.append({"type": "tool/call", "name": name, "ts": ts, "seq": seq, "detail": json.dumps(data.get("arguments") or data.get("input") or {}, ensure_ascii=False)[:300] if isinstance(data.get("arguments") or data.get("input"), (dict, list)) else str(data.get("arguments") or data.get("input") or "")[:300]})
            timeline.append({"seq": seq, "type": "tool", "label": f"调用工具 · {name}", "text": "", "ts": ts})
        elif etype in ("tool/result", "tool/call/completed"):
            name = data.get("name") or data.get("toolName") or data.get("tool") or "工具"
            detail = data.get("output") if "output" in data else data.get("result", data.get("text", ""))
            if isinstance(detail, (dict, list)):
                detail = json.dumps(detail, ensure_ascii=False)
            acts.append({"type": "tool/result", "name": name, "ts": ts, "seq": seq, "detail": str(detail)[:400]})
            timeline.append({"seq": seq, "type": "tool", "label": f"工具完成 · {name}", "text": str(detail)[:200], "ts": ts})
        elif etype == "turn/start":
            timeline.append({"seq": seq, "type": "stage", "label": f"开始第 {data.get('turn', '?')} 轮", "text": "", "ts": ts})
        elif etype == "turn/end":
            reason = (data.get("reason") or {}).get("kind") if isinstance(data.get("reason"), dict) else data.get("reason")
            timeline.append({"seq": seq, "type": "stage", "label": "本轮结束" + (f" · {reason}" if reason else ""), "text": "", "ts": ts})
        elif etype == "todo/write":
            timeline.append({"seq": seq, "type": "todo", "label": "更新任务清单", "text": "", "ts": ts})
        elif etype in ("request/approval", "approval/request", "request/question"):
            timeline.append({"seq": seq, "type": "approval", "label": "等待审批/输入", "text": "", "ts": ts})
    return msgs[-120:], acts[-80:], timeline[-120:]


# ---------------------------------------------------------------------------
# 会话
# ---------------------------------------------------------------------------
async def _hermes_sessions(limit: int = 60) -> tuple[list[dict], str | None]:
    data, err = await hermes_get("/api/sessions", {"limit": limit, "offset": 0})
    if err:
        return [], err
    out = []
    for s in data.get("data") or []:
        if s.get("hidden"):
            continue
        title = s.get("title") or (s.get("preview") or "").strip()[:40] or "未命名会话"
        last_active = s.get("last_active") or 0
        # Hermes 的 api_server 会话结束时不写 ended_at，用「最近 3 分钟有活动」判定运行中
        recently_active = bool(last_active) and (time.time() - float(last_active)) < 180
        out.append({
            "id": s.get("id"),
            "title": title,
            "agent": "hermes",
            "live": s.get("ended_at") is None and bool(s.get("message_count")) and recently_active,
            "archived": bool(s.get("archived")),
            "created_at": int((s.get("started_at") or 0) * 1000),
            "updated_at": int((s.get("last_active") or s.get("started_at") or 0) * 1000),
            "preview": (s.get("preview") or "")[:80],
            "message_count": s.get("message_count") or 0,
            "tool_count": s.get("tool_call_count") or 0,
            "tokens": (s.get("input_tokens") or 0) + (s.get("output_tokens") or 0),
            "source": s.get("source"),
        })
    out.sort(key=lambda x: x.get("updated_at") or 0, reverse=True)
    return out, None


async def _dsh_sessions(limit: int = 80) -> tuple[list[dict], str | None]:
    data, err = await dsh_get("/m/api/sessions")
    if err:
        return [], err
    out = []
    for s in data.get("sessions") or []:
        out.append({
            "id": s.get("id"),
            "title": s.get("title") or "未命名会话",
            "agent": "dsh",
            "live": bool(s.get("live")),
            "archived": bool(s.get("archived")),
            "created_at": int(s.get("createdAt") or 0),
            "updated_at": int(s.get("lastMessageAt") or s.get("lastActivity") or s.get("createdAt") or 0),
            "preview": "",
            "message_count": None,
            "tool_count": None,
            "tokens": None,
            "cwd": s.get("cwd"),
            "source": "dsh",
        })
    out.sort(key=lambda x: x.get("updated_at") or 0, reverse=True)
    return out[:limit], None


# ---------------------------------------------------------------------------
# 智能体状态
# ---------------------------------------------------------------------------
async def _agent_hermes() -> dict[str, Any]:
    t0 = time.perf_counter()
    health, err = await hermes_get("/v1/health", timeout=6.0, auth=False)
    latency = int((time.perf_counter() - t0) * 1000)
    meta = AGENT_META["hermes"]
    if err:
        return {"id": "hermes", **meta, "status": "offline", "latency_ms": latency, "detail": err,
                "version": None, "current": None, "session_count": None, "online": False}
    sessions, serr = await _hermes_sessions(30)
    running = [s for s in sessions if s["live"]]
    current = running[0]["title"] if running else None
    return {
        "id": "hermes", **meta, "status": "online", "latency_ms": latency,
        "detail": "API Server 在线 · 会话与工具可直连" if not serr else f"健康，但会话列表失败：{serr}",
        "version": health.get("version"), "current": current,
        "session_count": len(sessions) if not serr else None, "running_count": len(running),
        "online": True, "capabilities": ["文字对话", "图片输入", "流式输出", "会话历史", "定时任务", "工具调用轨迹"],
    }


async def _agent_dsh() -> dict[str, Any]:
    t0 = time.perf_counter()
    data, err = await dsh_get("/m/api/bootstrap", timeout=6.0)
    latency = int((time.perf_counter() - t0) * 1000)
    meta = AGENT_META["dsh"]
    if err:
        return {"id": "dsh", **meta, "status": "offline", "latency_ms": latency, "detail": err,
                "version": None, "current": None, "session_count": None, "online": False}
    agents = data.get("agents") or []
    running = [a for a in agents if a.get("status") == "running"]
    plugin = data.get("plugin") or {}
    version = None
    if isinstance(plugin, dict):
        version = plugin.get("version")
    return {
        "id": "dsh", **meta, "status": "online", "latency_ms": latency,
        "detail": f"DSH 移动接口在线 · 运行中 {len(running)} 个会话",
        "version": version, "current": running[0].get("title") if running else None,
        "session_count": len(data.get("sessions") or []), "running_count": len(running),
        "online": True, "capabilities": ["文字对话", "流式阶段", "会话历史", "文件/终端任务", "实时事件流", "任务清单"],
    }


async def _agent_codex() -> dict[str, Any]:
    meta = AGENT_META["codex"]
    codex = None
    for p in ("/usr/local/bin/codex", "/usr/bin/codex", "/opt/data/home/.local/bin/codex"):
        if Path(p).exists():
            codex = p
            break
    if codex:
        return {"id": "codex", **meta, "status": "online", "latency_ms": None, "detail": f"检测到 CLI：{codex}（适配器待实现）",
                "version": None, "current": None, "session_count": None, "online": True}
    return {"id": "codex", **meta, "status": "unavailable", "latency_ms": None,
            "detail": "本机未安装 Codex CLI；Mac 上 Codex 凭据不可非交互读取，暂不具备真实接入条件",
            "version": None, "current": None, "session_count": None, "online": False}


async def _agent_ops(tasks: dict[str, Any]) -> dict[str, Any]:
    meta = AGENT_META["ops"]
    jobs = tasks.get("scheduled") or []
    h_jobs = [j for j in jobs if j.get("agent") == "hermes"]
    enabled = [j for j in h_jobs if j.get("enabled")]
    running = [j for j in h_jobs if j.get("running")]
    if tasks.get("hermes_error") and tasks.get("dsh_error"):
        status = "offline"
    else:
        status = "online"
    return {
        "id": "ops", **meta, "status": status, "latency_ms": None,
        "detail": f"由 Hermes 定时任务与守护脚本承载 · 启用 {len(enabled)} 项，运行中 {len(running)} 项；无独立对话人格",
        "version": None, "current": (running[0]["title"] if running else None),
        "session_count": None, "online": status == "online", "available": False,
        "capabilities": ["系统指标", "定时任务", "服务健康", "Token 与费用"],
    }


# ---------------------------------------------------------------------------
# 设备
# ---------------------------------------------------------------------------
async def _probe_server() -> dict[str, Any]:
    cmd = (
        "nproc; cat /proc/loadavg; free -b | awk 'NR==2{print $2\" \"$3\" \"$7}'; "
        "df -B1 / | awk 'NR==2{print $2\" \"$3\" \"$4\" \"$5}'; uptime -s; "
        "uname -sr"
    )
    rc, out, err = await ssh_server(cmd, timeout=8.0)
    if rc != 0:
        return {"online": False, "error": (err or out or "ssh failed").strip()[:160]}
    lines = [ln.strip() for ln in out.splitlines()]
    try:
        ncpu = int(lines[0])
        load = [float(x) for x in lines[1].split()[:3]]
        mem = [int(x) for x in lines[2].split()[:3]]
        disk_parts = lines[3].split()
        disk = [int(x) for x in disk_parts[:3]]
        boot = lines[4] if len(lines) > 4 else ""
        kernel = lines[5] if len(lines) > 5 else ""
        return {
            "online": True, "ncpu": ncpu, "load": load,
            "mem_total": mem[0], "mem_used": mem[1], "mem_avail": mem[2],
            "disk_total": disk[0], "disk_used": disk[1], "disk_avail": disk[2],
            "disk_pct": disk_parts[3].rstrip("%") if len(disk_parts) > 3 else "",
            "boot": boot, "kernel": kernel,
        }
    except Exception:
        return {"online": False, "error": "无法解析主机指标"}


async def _probe_mac() -> dict[str, Any]:
    rc, out, err = await ssh_mac("sw_vers -productVersion 2>/dev/null; sysctl -n hw.model 2>/dev/null; uptime | cut -c1-70", timeout=7.0)
    if rc != 0:
        return {"online": False, "error": (err or out or "ssh failed").strip()[:160]}
    lines = [ln.strip() for ln in out.splitlines() if ln.strip()]
    if not lines:
        return {"online": False, "error": "无输出"}
    return {"online": True, "macos": lines[0], "model": lines[1] if len(lines) > 1 else "", "uptime": lines[2] if len(lines) > 2 else ""}


async def _probe_mitv() -> dict[str, Any]:
    script = "/opt/data/mitvcinema/tv_cloud.py"
    if not Path(script).exists():
        return {"online": None, "error": "电视桥脚本不存在"}
    rc, out, err = await run_cmd(["python3", script, "status"], timeout=3.0)
    last = (out or "").strip().splitlines()[-1] if (out or "").strip() else ""
    try:
        data = json.loads(last) if last else {}
    except Exception:
        data = {}
    if not data.get("ok"):
        return {"online": None, "error": data.get("error") or (err.strip()[:120] if err else "电视无响应")}
    result = data.get("result")
    flag = result.get("online") if isinstance(result,dict) else None
    if flag is None and isinstance(result,dict) and isinstance(result.get("volume"),(int,float)): flag = True
    return {"online": flag if isinstance(flag,bool) else None, "bridge": True, "result": result}


def _cache_fresh(cache: dict[str, Any], ttl: float) -> bool:
    return bool(cache.get("data")) and (time.time() - cache["at"]) < ttl


async def _probe_zero() -> dict[str, Any]:
    readme = Path("/opt/data/tianshu-116/README.md")
    version = ""
    if readme.exists():
        try:
            first = readme.read_text(encoding="utf-8", errors="ignore").splitlines()[0]
            m = re.search(r"天枢\s*([0-9][\w.]+)", first)
            version = m.group(1) if m else ""
        except Exception:
            pass
    ts_task = asyncio.create_task(ssh_server("tailscale status --json", timeout=7.0))
    beat_task = asyncio.create_task(ssh_server(
        "python3 -c \"import sqlite3; c=sqlite3.connect('file:/opt/hermes-agent/data/state.db?mode=ro', uri=True); r=c.execute('select max(last_heartbeat) from gateway_heartbeats').fetchone(); print(r[0] if r else '')\"",
        timeout=7.0,
    ))
    (rc, out, err), (brc, bout, berr) = await asyncio.gather(ts_task, beat_task)
    peer = None
    if rc == 0 and out:
        try:
            d = json.loads(out)
            for p in (d.get("Peer") or {}).values():
                names = " ".join([str(p.get("HostName") or ""), str(p.get("DNSName") or "")]).lower()
                if "cardputer-zero" in names or "cardputer" in names:
                    peer = p
                    break
        except Exception:
            pass
    beat = None
    try:
        if brc == 0 and bout.strip():
            beat = float(bout.strip().splitlines()[-1])
    except Exception:
        beat = None
    now = time.time()
    beat_age = int(now - beat) if beat else None
    peer_online = bool(peer and peer.get("Online"))
    online = peer_online and beat_age is not None and beat_age < 3600
    if online:
        summary = f"在线 · 天枢 {version or '0.4.x'} · 心跳 {beat_age} 秒前"
        state = "online"
    elif peer_online and beat_age is not None and beat_age >= 3600:
        summary = f"Tailscale 在线，但云桥心跳已过期 {beat_age // 60} 分钟（{version or '天枢'}）"
        state = "fault"
    elif beat_age is not None and beat_age < 3600:
        summary = f"云桥心跳正常（{beat_age} 秒前），Tailscale 未在线"
        state = "fault"
    else:
        summary = "离线：未发现 Tailscale 在线节点，云桥心跳不可用"
        state = "offline"
    return {
        "online": online, "state": state, "version": version or None, "summary": summary,
        "tailscale": {"online": peer_online, "ip": (peer or {}).get("TailscaleIPs"), "host": (peer or {}).get("HostName"),
                      "last_seen": (peer or {}).get("LastSeen"), "os": (peer or {}).get("OS")} if peer else None,
        "heartbeat": beat, "heartbeat_age_sec": beat_age,
        "source": "Tailscale peers + /opt/tianshu gateway heartbeats + /opt/data/tianshu-116",
    }



async def _build_devices(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_device_cache, 40):
        return _device_cache["data"]
    tasks = [_probe_server(), _probe_mac(), _probe_mitv(), _probe_zero(), _probe_c152()]
    server, mac, mitv, zero, c152 = await asyncio.gather(*[asyncio.create_task(t) for t in tasks])
    now = _now_ms()

    def st(x: bool, alt: str = "offline") -> str:
        return "online" if x else alt

    devices = [
        {
            "id": "server", "name": "云服务器", "type": "服务器", "icon": "server",
            "subtitle": "120.53.91.20 · Ubuntu 24.04", "status": st(bool(server.get("online"))),
            "online": bool(server.get("online")),
            "summary": (f"{server.get('ncpu','?')} 核 · 负载 {server.get('load',[0])[0]:.2f} · 内存 {server.get('mem_used',0)/1e9:.1f}/{server.get('mem_total',0)/1e9:.1f} GB" if server.get("online") else f"SSH 探测失败：{server.get('error','')}"),
            "detail": server, "last_seen": now, "actions": [], "source": "SSH 只读采集",
        },
        {
            "id": "mac", "name": "Mac", "type": "电脑", "icon": "laptop",
            "subtitle": "SSH 已配对", "status": st(bool(mac.get("online"))), "online": bool(mac.get("online")),
            "summary": (f"macOS {mac.get('macos','?')} · {mac.get('model','')}" if mac.get("online") else f"SSH 探测失败：{mac.get('error','')}"),
            "detail": mac, "last_seen": now, "actions": [], "source": "SSH 只读采集",
        },
        {
            "id": "mitv", "name": "小米电视", "type": "客厅设备", "icon": "tv",
            "subtitle": "MiTV A65 · 云桥接", "status": st(mitv["online"]) if mitv.get("online") is not None else "unknown", "online": mitv.get("online"),
            "summary": ("电视在线，可读取音量与播放状态" if mitv.get("online") else ("设备报告离线" if mitv.get("online") is False else mitv.get("error") or "云桥可达，未提供电视在线状态")),
            "detail": mitv, "last_seen": now if mitv.get("online") else None,
            "actions": ["status", "volume_up", "volume_down", "open_mitvhub"], "requires_unlock": True,
            "source": "既有 MiTV 云桥（tv_cloud.py）",
        },
        {
            "id": "zero", "name": "天枢 Zero", "type": "掌上终端", "icon": "chip",
            "subtitle": "Cardputer Zero · 天枢 0.4.x", "status": zero.get("state", "offline"),
            "online": bool(zero.get("online")), "summary": zero.get("summary", "状态未知"),
            "detail": zero, "last_seen": now, "actions": [], "source": zero.get("source", ""),
        },
        {
            "id": "c152", "name": "C152 对讲机", "type": "随身设备", "icon": "talk",
            "subtitle": "C152 Bridge · 443 WSS", "status": c152.get("state", "offline"),
            "online": bool(c152.get("online")), "summary": c152.get("summary", ""),
            "detail": c152, "last_seen": now, "actions": [], "source": c152.get("source", ""),
        },
    ]
    data = {"devices": devices, "fetched_at": now}
    _device_cache.update(at=time.time(), data=data)
    return data


# ---------------------------------------------------------------------------
# 任务中心
# ---------------------------------------------------------------------------
def _hermes_job_view(j: dict[str, Any]) -> dict[str, Any]:
    live = j.get("live_execution") or j.get("latest_execution")
    running = bool(isinstance(live, dict) and live.get("status") in ("running", "in_progress"))
    return {
        "id": j.get("id"), "agent": "hermes", "kind": "cron",
        "title": j.get("name") or j.get("id"),
        "status": "running" if running else ("scheduled" if j.get("enabled") else "paused"),
        "enabled": bool(j.get("enabled")),
        "schedule": j.get("schedule_display") or ((j.get("schedule") or {}).get("expr") if isinstance(j.get("schedule"), dict) else ""),
        "last_status": j.get("last_status"),
        "last_error": (j.get("last_error") or "")[:200] or None,
        "last_run_at": j.get("last_run_at"),
        "next_run_at": j.get("next_run_at"),
        "running": running,
        "stage": "执行中" if running else ("已启用" if j.get("enabled") else "已暂停"),
        "error": False,
    }


def _dsh_schedule_view(s: dict[str, Any]) -> dict[str, Any]:
    timing = s.get("timing") or {}
    return {
        "id": s.get("id"), "agent": "dsh", "kind": "cron",
        "title": s.get("title") or s.get("id"),
        "status": "running" if s.get("running") else ("scheduled" if s.get("status") == "active" else "paused"),
        "enabled": s.get("status") == "active",
        "schedule": timing.get("rrule", "").splitlines()[-1] if timing.get("rrule") else timing.get("kind", ""),
        "last_status": None, "last_error": None,
        "last_run_at": (s.get("lastDelivery") or {}).get("deliveredAt"),
        "next_run_at": s.get("nextAt"),
        "running": bool(s.get("running")),
        "stage": "执行中" if s.get("running") else ("已启用" if s.get("status") == "active" else "已暂停"),
        "error": False,
    }


def _counts_desc(n: int) -> str:
    return ["无工具调用", "1 次工具调用", f"{n} 次工具调用"][min(n, 2)] if n < 2 else f"{n} 次工具调用"


async def _build_tasks() -> dict[str, Any]:
    h_jobs_task = asyncio.create_task(hermes_get("/api/jobs"))
    h_sess_task = asyncio.create_task(_hermes_sessions(40))
    d_sess_task = asyncio.create_task(_dsh_sessions(80))
    d_boot_task = asyncio.create_task(dsh_get("/m/api/bootstrap"))
    d_sched_task = asyncio.create_task(dsh_get("/m/api/schedules"))
    (h_jobs, h_job_err), (h_sess, h_sess_err), (d_sess, d_sess_err), (d_boot, d_boot_err), (d_sched, d_sched_err) = await asyncio.gather(
        h_jobs_task, h_sess_task, d_sess_task, d_boot_task, d_sched_task
    )

    active: list[dict[str, Any]] = []
    scheduled: list[dict[str, Any]] = []

    # Hermes 运行中的会话
    for s in h_sess:
        if s.get("live"):
            active.append({
                "id": s["id"], "agent": "hermes", "kind": "session", "title": s["title"],
                "status": "running", "stage": "任务进行中", "tool_count": s.get("tool_count") or 0,
                "tokens": s.get("tokens"),
                "started_at": s.get("created_at"), "updated_at": s.get("updated_at"),
                "detail": f"Hermes 会话运行中 · {_counts_desc(s.get('tool_count') or 0)}",
                "can_stop": True,
            })

    # Hermes 定时任务
    for j in (h_jobs or {}).get("jobs") or []:
        v = _hermes_job_view(j)
        if v["enabled"] or v["running"]:
            scheduled.append(v)
        if v["running"]:
            active.append({
                "id": v["id"], "agent": "hermes", "kind": "job", "title": v["title"],
                "status": "running", "stage": "定时任务执行中", "started_at": v.get("last_run_at"),
                "updated_at": _now_ms(), "detail": f"调度：{v['schedule'] or '手动'}", "can_stop": False,
            })

    # DSH 实时会话
    status_by_sid: dict[str, str] = {}
    for a in (d_boot or {}).get("agents") or []:
        if a.get("sessionId"):
            status_by_sid[a["sessionId"]] = a.get("status") or "running"
    for s in d_sess:
        if not s.get("live"):
            continue
        sid = s["id"]
        st = status_by_sid.get(sid, "idle")
        if st != "running":
            # DSH 的 live 只表示会话已加载；只有 agent 真实 running 才算运行中任务
            continue
        jobs = None
        todos = None
        try:
            jd, je = await dsh_get("/m/api/jobs", {"sessionId": sid}, timeout=6.0)
            if not je:
                jobs = jd.get("jobs") or []
        except Exception:
            jobs = None
        try:
            td, te = await dsh_get("/m/api/todos", {"sessionId": sid}, timeout=6.0)
            if not te:
                todos = td.get("todos")
        except Exception:
            todos = None
        job_desc = ""
        if jobs:
            job_desc = f" · {len(jobs)} 个后台作业"
        if todos:
            done = sum(1 for t in todos if isinstance(t, dict) and t.get("status") == "completed")
            job_desc += f" · 清单 {done}/{len(todos)}"
        active.append({
            "id": sid, "agent": "dsh", "kind": "session", "title": s["title"],
            "status": "running", "stage": ("执行中" if st == "running" else f"状态：{st}"),
            "tool_count": None, "started_at": s.get("created_at"), "updated_at": s.get("updated_at"),
            "detail": f"DSH 会话 · {s.get('cwd') or ''}{job_desc}",
            "jobs": jobs, "todos": todos, "can_stop": True,
        })

    # DSH 定时任务
    for sc in (d_sched or {}).get("items") or []:
        v = _dsh_schedule_view(sc)
        scheduled.append(v)
        if v["running"]:
            active.append({
                "id": v["id"], "agent": "dsh", "kind": "job", "title": v["title"],
                "status": "running", "stage": "定时任务执行中", "started_at": _now_ms(),
                "updated_at": _now_ms(), "detail": "DSH 定时任务", "can_stop": False,
            })

    active.sort(key=lambda x: x.get("updated_at") or 0, reverse=True)
    scheduled.sort(key=lambda x: (0 if x.get("running") else 1, x.get("title") or ""))

    history = []
    for s in d_sess:
        if not s.get("live"):
            history.append({**s, "state": "已完成" if s.get("updated_at") else "无活动"})
    for s in h_sess[:12]:
        if not s.get("live") and not s.get("archived"):
            history.append({**s, "state": "已完成"})
    history.sort(key=lambda x: x.get("updated_at") or 0, reverse=True)
    history = history[:12]

    return {
        "active": active, "scheduled": scheduled, "history": history,
        "errors": {"hermes": h_job_err or h_sess_err, "dsh": d_sess_err or d_boot_err or d_sched_err},
        "fetched_at": _now_ms(),
    }


# ---------------------------------------------------------------------------
# 运维与通知
# ---------------------------------------------------------------------------
async def _build_ops() -> dict[str, Any]:
    # 主机指标（缓存 15s）
    if not _cache_fresh(_host_cache, 15):
        _host_cache.update(at=time.time(), data=await _probe_server())
    host = _host_cache["data"]

    # 智能体健康
    hermes_task = asyncio.create_task(_agent_hermes())
    dsh_task = asyncio.create_task(_agent_dsh())

    # Hermes 用量（API Server 可见的最近 200 个会话）
    hs_task = asyncio.create_task(hermes_get("/api/sessions", {"limit": 200, "offset": 0}))
    # DSH 用量（最近 12 个会话逐个汇总）
    ds_task = asyncio.create_task(_dsh_sessions(20))
    (h_agent, d_agent), (hs_data, hs_err), (ds_list, ds_err) = await asyncio.gather(
        asyncio.gather(hermes_task, dsh_task), hs_task, ds_task
    )

    usage = {"hermes": None, "dsh": None, "errors": {}}
    if hs_data:
        rows = hs_data.get("data") or []
        usage["hermes"] = {
            "sessions": len(rows),
            "input": sum(int(r.get("input_tokens") or 0) for r in rows),
            "output": sum(int(r.get("output_tokens") or 0) for r in rows),
            "cache_read": sum(int(r.get("cache_read_tokens") or 0) for r in rows),
            "cost_usd": round(sum(float(r.get("estimated_cost_usd") or 0) for r in rows), 6),
            "scope": f"API Server 最近 {len(rows)} 个会话",
        }
    else:
        usage["errors"]["hermes"] = hs_err

    if ds_list:
        recent = [s for s in ds_list if not s.get("archived")][:12]
        sem = asyncio.Semaphore(6)

        async def one(sid: str):
            async with sem:
                d, e = await dsh_get("/m/api/usage", {"sessionId": sid}, timeout=6.0)
                return d, e

        results = await asyncio.gather(*[one(s["id"]) for s in recent]) if recent else []
        agg = {"sessions": 0, "input": 0, "output": 0, "cache_read": 0, "reasoning": 0}
        for d, e in results:
            u = (d or {}).get("usage") if isinstance(d, dict) else None
            if not u:
                continue
            agg["sessions"] += 1
            agg["input"] += int(u.get("inputTokens") or 0)
            agg["output"] += int(u.get("outputTokens") or 0)
            agg["cache_read"] += int(u.get("cacheReadTokens") or 0)
            agg["reasoning"] += int(u.get("reasoningTokens") or 0)
        agg["scope"] = f"DSH 最近 {len(recent)} 个会话（成功读取 {agg['sessions']} 个）"
        usage["dsh"] = agg
    else:
        usage["errors"]["dsh"] = ds_err

    # 定时任务
    hj, hj_err = await hermes_get("/api/jobs")
    hermes_jobs = [_hermes_job_view(j) for j in (hj or {}).get("jobs") or []]
    dsch, dsch_err = await dsh_get("/m/api/schedules")
    dsh_sched = [_dsh_schedule_view(s) for s in (dsch or {}).get("items") or []]

    # 服务守护记录
    guard = _load_json(Path("/opt/data/state/dsh_web_guard.json"), {})
    guard_record = None
    if guard:
        guard_record = {
            "checked_at": guard.get("checked_at"), "http": guard.get("http"),
            "action": guard.get("action"), "pid": guard.get("pid"),
        }

    # 通知
    notes = await _build_notifications()
    certificates, aiops, voice = await asyncio.gather(_probe_certs(), _probe_aiops(), _probe_voice())

    return {
        "host": host, "agents": [h_agent, d_agent], "usage": usage,
        "jobs": {"hermes": hermes_jobs, "dsh": dsh_sched,
                 "errors": {"hermes": hj_err, "dsh": dsch_err}},
        "guard": guard_record,
        "certificates": certificates, "aiops": aiops, "voice": voice,
        "audit": _read_audit(12),
        "notification_unread": notes.get("unread", 0),
        "fetched_at": _now_ms(),
    }


def _local_alerts() -> list[dict[str, Any]]:
    alerts = _load_json(ALERTS_FILE, [])
    return alerts if isinstance(alerts, list) else []


def _add_alert(kind: str, title: str, detail: str, agent: str = "nexus") -> None:
    alerts = _local_alerts()
    alerts.insert(0, {
        "id": f"local-{uuid.uuid4().hex[:12]}", "agent": agent, "kind": kind,
        "title": title, "detail": detail, "time": _now_ms(), "sessionId": None,
    })
    _save_json(ALERTS_FILE, alerts[:100])


async def _build_notifications() -> dict[str, Any]:
    read_ids = set(_load_json(READ_FILE, []))
    items: list[dict[str, Any]] = []
    dsh, err = await dsh_get("/m/api/notifications", timeout=8.0)
    if not err:
        for n in (dsh or {}).get("items") or []:
            kind = n.get("kind") or "info"
            sid = n.get("sessionId")
            threshold = n.get("threshold") if isinstance(n.get("threshold"), dict) else {}
            target = {"type": "session", "id": sid, "agent": "dsh"} if sid else {"type": "message", "id": n.get("id")}
            items.append({
                "id": n.get("id"), "agent": "dsh", "kind": kind,
                "title": n.get("title") or "DSH 通知", "detail": n.get("detail") or "",
                "time": n.get("time") or 0, "sessionId": sid,
                "unread": n.get("id") not in read_ids,
                "target": target,
                "actionable": bool(kind in ("completed", "failed", "alert", "error", "approval", "question") or sid),
                "how_to_handle": "打开对应 DSH 会话查看结果" if sid else "查看通知详情",
                "threshold": threshold or None,
            })
    for a in _local_alerts():
        items.append({
            **a,
            "unread": a.get("id") not in read_ids,
            "target": {"type": "device" if a.get("agent") in ("hermes", "dsh") else "alert", "id": a.get("agent") or "nexus"},
            "actionable": a.get("kind") == "alert",
            "how_to_handle": "打开运维中心查看服务状态" if a.get("kind") == "alert" else "已自动恢复，无需操作",
        })
    items.sort(key=lambda x: x.get("time") or 0, reverse=True)
    unread = sum(1 for i in items if i.get("unread"))
    actionable_unread = sum(1 for i in items if i.get("unread") and i.get("actionable"))
    return {"items": items[:100], "unread": unread, "actionable_unread": actionable_unread, "dsh_error": err}


# ---------------------------------------------------------------------------
# 应用
# ---------------------------------------------------------------------------
async def _poller():
    """轻量健康巡检：只在状态翻转时写一条真实告警，不调用模型。"""
    global _health_state
    prev = _load_json(HEALTH_FILE, {}) if isinstance(_load_json(HEALTH_FILE, {}), dict) else {}
    _health_state = {k: bool(v) for k, v in prev.items() if k in ("hermes", "dsh")}
    while True:
        try:
            h_data, h_err = await hermes_get("/v1/health", timeout=5.0, auth=False)
            d_data, d_err = await dsh_get("/m/api/bootstrap", timeout=5.0)
            now = {"hermes": not bool(h_err), "dsh": not bool(d_err)}
            changed = False
            for k, v in now.items():
                if k in _health_state and _health_state[k] and not v:
                    _add_alert("alert", ("Hermes 离线" if k == "hermes" else "DSH 离线"),
                               (h_err if k == "hermes" else d_err) or "健康检查失败", agent=k)
                    changed = True
                elif k in _health_state and not _health_state[k] and v:
                    _add_alert("info", ("Hermes 恢复在线" if k == "hermes" else "DSH 恢复在线"),
                               "健康检查通过", agent=k)
                    changed = True
            if _health_state != now:
                _health_state = now
                _save_json(HEALTH_FILE, now)
            if changed:
                pass
            # 后台预热设备缓存，避免用户打开首页时等待设备探测
            await _build_devices()
        except Exception:
            pass
        await asyncio.sleep(45)


# ---------------------------------------------------------------------------
# v0.3.1 扩展路由：附件/预览/会话覆盖层、全双工语音编排、Zero 事件总线
# ---------------------------------------------------------------------------
def _zero_event_notify(ev: dict[str, Any]) -> None:
    for q in list(EVENT_SUBS):
        try:
            q.put_nowait(ev)
        except Exception:
            pass


try:
    from features_api import init_features as _init_features
    _FEATURES_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _init_features = None  # type: ignore[assignment]
    _FEATURES_ERR = f"{type(_exc).__name__}: {_exc}"

try:
    import voice_rt as _voice_rt
    _VOICE_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _voice_rt = None  # type: ignore[assignment]
    _VOICE_ERR = f"{type(_exc).__name__}: {_exc}"

try:
    from adapters.zero_bus import default_service as _zero_service, make_router as _zero_make_router, run_sync_loop as _zero_sync_loop
    _ZERO_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _zero_service = None  # type: ignore[assignment]
    _zero_make_router = None  # type: ignore[assignment]
    _zero_sync_loop = None  # type: ignore[assignment]
    _ZERO_ERR = f"{type(_exc).__name__}: {_exc}"

# v0.4 模块（失败不影响既有功能，挂载异常仅记录日志）
try:
    from providers_api import build_router as _providers_build_router
    _PROVIDERS_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _providers_build_router = None  # type: ignore[assignment]
    _PROVIDERS_ERR = f"{type(_exc).__name__}: {_exc}"
try:
    from dot_api import build_router as _dot_build_router
    _DOT_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _dot_build_router = None  # type: ignore[assignment]
    _DOT_ERR = f"{type(_exc).__name__}: {_exc}"
try:
    from dsh_server_api import build_router as _dsh_server_build_router
    _DSH_SERVER_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _dsh_server_build_router = None  # type: ignore[assignment]
    _DSH_SERVER_ERR = f"{type(_exc).__name__}: {_exc}"
try:
    from dsh_mac_api import build_router as _dsh_mac_build_router
    _DSH_MAC_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _dsh_mac_build_router = None  # type: ignore[assignment]
    _DSH_MAC_ERR = f"{type(_exc).__name__}: {_exc}"
try:
    from codex_api import build_router as _codex_build_router
    _CODEX_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _codex_build_router = None  # type: ignore[assignment]
    _CODEX_ERR = f"{type(_exc).__name__}: {_exc}"
try:
    from device_ops_api import build_router as _device_ops_build_router
    _DEVICE_OPS_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _device_ops_build_router = None  # type: ignore[assignment]
    _DEVICE_OPS_ERR = f"{type(_exc).__name__}: {_exc}"
try:
    from projects_tasks_api import build_router as _projects_tasks_build_router
    _PROJECTS_TASKS_ERR = ""
except Exception as _exc:  # noqa: BLE001
    _projects_tasks_build_router = None  # type: ignore[assignment]
    _PROJECTS_TASKS_ERR = f"{type(_exc).__name__}: {_exc}"


@asynccontextmanager
async def lifespan(app: FastAPI):
    _init_events_db()
    task = asyncio.create_task(_poller())
    watcher = asyncio.create_task(_task_event_watcher())
    zero_task = None
    if _zero_service is not None and _zero_sync_loop is not None:
        try:
            _zero_service.db_path = EVENTS_DB
            _zero_service.event_sink = _zero_event_notify
            zero_task = asyncio.create_task(_zero_sync_loop(_zero_service, 15))
        except Exception:
            zero_task = None
    try:
        yield
    finally:
        task.cancel(); watcher.cancel()
        if zero_task is not None:
            zero_task.cancel()
        await CLIENT.aclose()
        await SSE_CLIENT.aclose()


app = FastAPI(title="天枢 Nexus", docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)

if _init_features is not None:
    app.include_router(_init_features(STATE))
if _voice_rt is not None:
    try:
        _voice_rt.configure(event_db=str(EVENTS_DB))
        app.include_router(_voice_rt.build_router(auth_dependency=require_auth))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("voice_rt mount failed: %s", _exc)
if _zero_service is not None and _zero_make_router is not None:
    try:
        _zero_service.db_path = EVENTS_DB
        _zero_service.event_sink = _zero_event_notify
        app.include_router(_zero_make_router(_zero_service, auth_dependency=require_auth))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("zero_bus mount failed: %s", _exc)


async def _tasks_cached(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_task_cache, 4):
        return _task_cache["data"]
    data = await _build_tasks()
    _record_task_journal(data)
    _task_cache.update(at=time.time(), data=data)
    return data


# ---------------------------------------------------------------------------
# v0.4 路由挂载（模型聊天 / Dot / DSH Server / DSH Mac / Codex / 设备运维 / 工程任务）
# ---------------------------------------------------------------------------
async def _v04_tasks_for_dot() -> dict[str, Any]:
    try:
        return await _tasks_cached()
    except Exception:
        return {"active": [], "scheduled": [], "history": [], "errors": {}}


async def _v04_notifications_for_dot() -> dict[str, Any]:
    try:
        return await _build_notifications()
    except Exception:
        return {"items": [], "unread": 0}


async def _v04_attention_for_dot() -> list[dict[str, Any]]:
    try:
        from device_ops_api import attention as _attention_fn
        res = await _attention_fn(_v04_notifications_for_dot)
        return res.get("items") if isinstance(res, dict) else []
    except Exception:
        return []


def _v04_event_task_stubs(agents: tuple[str, ...], limit: int = 30) -> list[dict[str, Any]]:
    """从统一事件库取最近有事件的任务，供任务中心 v2 合成（Codex / DSH Mac / Zero）。"""
    out: list[dict[str, Any]] = []
    try:
        con = sqlite3.connect(f"file:{EVENTS_DB}?mode=ro", uri=True, timeout=2)
        try:
            for ag in agents:
                rows = con.execute(
                    "SELECT task_id, MAX(ts) AS mts FROM task_events WHERE agent = ? GROUP BY task_id ORDER BY mts DESC LIMIT ?",
                    (ag, limit),
                ).fetchall()
                for tid, mts in rows:
                    out.append({"id": tid, "agent": ag, "updated_at": mts, "source": "events.db.task_events"})
        finally:
            con.close()
    except Exception:
        pass
    return out


async def _v04_mac_tasks_for_v2() -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    try:
        from dsh_mac_api import list_tasks as _mac_list_tasks
        got = await _mac_list_tasks(50)
        if isinstance(got, list):
            items.extend(got)
    except Exception:
        pass
    seen = {str(i.get("id")) for i in items if isinstance(i, dict)}
    for stub in _v04_event_task_stubs(("dsh-mac",), 20):
        if str(stub.get("id")) not in seen:
            items.append(stub)
            seen.add(str(stub.get("id")))
    return items


async def _v04_codex_tasks_for_v2() -> list[dict[str, Any]]:
    items = await asyncio.to_thread(_v04_event_task_stubs, ("codex", "zero"), 30)
    # 合并 Codex 本地 transcript 中的会话（如果模块暴露）以避免仅完成轮次缺失
    try:
        from codex_api import list_task_stubs as _codex_stubs  # type: ignore[attr-defined]
        extra = await _codex_stubs()
        if isinstance(extra, list):
            seen = {str(i.get("id")) for i in items if isinstance(i, dict)}
            for e in extra:
                if isinstance(e, dict) and str(e.get("id")) not in seen:
                    items.append(e)
                    seen.add(str(e.get("id")))
    except Exception:
        pass
    return items


_providers_router = None
if _providers_build_router is not None:
    try:
        _providers_router = _providers_build_router(STATE, auth_dependency=require_auth, emit_event=_emit_event)
        app.include_router(_providers_router)
    except Exception as _exc:  # noqa: BLE001
        _providers_router = None
        logging.getLogger("nexus").warning("providers_api mount failed: %s", _exc)
if _dot_build_router is not None:
    try:
        app.include_router(_dot_build_router(
            auth_dependency=require_auth, state_dir=STATE,
            get_tasks=_v04_tasks_for_dot, get_notifications=_v04_notifications_for_dot,
            get_attention=_v04_attention_for_dot,
        ))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("dot_api mount failed: %s", _exc)
if _dsh_server_build_router is not None:
    try:
        app.include_router(_dsh_server_build_router(auth_dependency=require_auth))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("dsh_server_api mount failed: %s", _exc)
if _dsh_mac_build_router is not None:
    try:
        app.include_router(_dsh_mac_build_router(auth_dependency=require_auth, emit_event=_emit_event))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("dsh_mac_api mount failed: %s", _exc)
if _codex_build_router is not None:
    try:
        app.include_router(_codex_build_router(auth_dependency=require_auth, emit_event=_emit_event, state_dir=STATE))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("codex_api mount failed: %s", _exc)
if _device_ops_build_router is not None:
    try:
        app.include_router(_device_ops_build_router(
            auth_dependency=require_auth, emit_event=_emit_event,
            notifications_provider=_v04_notifications_for_dot,
        ))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("device_ops_api mount failed: %s", _exc)
async def _v04_task_detail_for_v2(agent: str, task_id: str):
    try:
        res = await api_task_detail(agent, task_id)
    except Exception:  # noqa: BLE001
        return None
    if isinstance(res, JSONResponse):
        return None
    return res


if _projects_tasks_build_router is not None:
    try:
        app.include_router(_projects_tasks_build_router(
            auth_dependency=require_auth, get_tasks=_v04_tasks_for_dot,
            get_task_detail=_v04_task_detail_for_v2,
            mac_tasks=_v04_mac_tasks_for_v2, codex_tasks=_v04_codex_tasks_for_v2,
        ))
    except Exception as _exc:  # noqa: BLE001
        logging.getLogger("nexus").warning("projects_tasks_api mount failed: %s", _exc)


@app.exception_handler(_Unauthorized)
async def _unauth_handler(request: Request, exc: _Unauthorized):
    return JSONResponse({"error": "unauthorized", "detail": "未登录或登录已过期"}, status_code=401)


@app.middleware("http")
async def _security_headers(request: Request, call_next):
    resp = await call_next(request)
    resp.headers.setdefault("X-Content-Type-Options", "nosniff")
    resp.headers.setdefault("Referrer-Policy", "no-referrer")
    resp.headers.setdefault("X-Frame-Options", "DENY")
    resp.headers.setdefault("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
    resp.headers.setdefault(
        "Content-Security-Policy",
        "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; "
        "script-src 'self'; connect-src 'self'; manifest-src 'self'; worker-src 'self'; "
        "frame-ancestors 'none'; base-uri 'self'; form-action 'self'",
    )
    return resp


@app.get("/healthz")
async def healthz():
    return {"ok": True, "service": "tianshu-nexus", "time": _now_ms()}


@app.middleware("http")
async def _csrf_guard(request: Request, call_next):
    if request.method in ("POST", "PUT", "PATCH", "DELETE") and request.url.path.startswith("/api/") and request.url.path != "/api/login":
        cookie = request.cookies.get(COOKIE)
        if not _verify(cookie):
            return JSONResponse({"error": "unauthorized", "detail": "未登录或登录已过期"}, status_code=401)
        token = request.headers.get("x-nexus-csrf", "")
        if not cookie or not hmac.compare_digest(token, _csrf_for(cookie)):
            return JSONResponse({"error": "csrf_failed", "detail": "请求校验失败，请刷新页面后重试"}, status_code=403)
    resp = await call_next(request)
    if request.url.path.startswith("/api/"):
        resp.headers.setdefault("Cache-Control", "no-store")
    return resp


@app.post("/api/login")
async def login(request: Request):
    if request.headers.get("x-forwarded-proto", "").strip().lower() == "http":
        return JSONResponse({"error": "https_required", "detail": "公网禁止明文登录，请使用 HTTPS 入口"}, status_code=403)
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    ip = _client_ip(request)
    fails, until = _login_fail.get(ip, (0, 0.0))
    if time.time() < until:
        _audit("login_rate_limited", f"ip={ip}", request)
        return JSONResponse({"error": "rate_limited", "detail": "尝试过多，请稍后再试", "retry_after": int(until - time.time()) + 1}, status_code=429)
    try:
        body = await request.json()
    except Exception:
        body = {}
    given = str(body.get("password") or "")
    if not _password_ok(given):
        fails += 1
        if fails >= 5:
            _login_fail[ip] = (0, time.time() + 300)
        else:
            _login_fail[ip] = (fails, 0.0)
        _audit("login_failed", f"ip={ip} count={fails}", request)
        return JSONResponse({"error": "bad_password", "detail": "口令不正确"}, status_code=401)
    _login_fail.pop(ip, None)
    exp = int(time.time()) + COOKIE_AGE
    cookie_value = _sign(exp)
    https = _is_https(request)
    resp = JSONResponse({"ok": True, "csrf": _csrf_for(cookie_value), "secure": https})
    resp.set_cookie(COOKIE, cookie_value, max_age=COOKIE_AGE, httponly=True, samesite="strict", path="/", secure=https)
    _audit("login_ok", f"https={https}", request)
    return resp


@app.post("/api/logout")
async def logout(request: Request):
    _audit("logout", "", request)
    resp = JSONResponse({"ok": True})
    resp.delete_cookie(COOKIE, path="/")
    return resp


@app.get("/api/nexus/tools", dependencies=[Depends(require_auth)])
async def live_toolsets():
    tools, skills = await asyncio.gather(hermes_get("/v1/toolsets"), hermes_get("/v1/skills"))
    def names(result, enabled):
        data = result[0] or {}
        return sorted({x["name"] for x in data.get("data",[]) if isinstance(x,dict)
                       and isinstance(x.get("name"),str) and (not enabled or
                       (x.get("configured") is True and x.get("enabled") is True))})
    return {"tools":names(tools,True), "skills":names(skills,False),
            "errors":[e for _,e in [tools,skills] if e]}


@app.post("/api/nexus/schedules", dependencies=[Depends(require_auth)])
async def schedule_action(request: Request):
    if not _origin_ok(request):
        return JSONResponse({"detail":"来源校验失败"},status_code=403)
    guard = _require_elevated(request)
    if guard is not None:
        return guard
    if not HERMES_KEY:
        return JSONResponse({"detail":"Hermes 未配置"},status_code=503)
    try:
        body = await request.json()
        action = body["action"]
        key = body.get("id","")
        if action not in ("create","edit","pause","resume","run","delete"):
            raise ValueError()
        if action != "create" and not re.fullmatch(r"[a-zA-Z0-9_-]{1,100}",key):
            raise ValueError()
        payload = {}
        if action in ("create","edit"):
            for field,limit in (("name",120),("schedule",160),("prompt",12000)):
                value = body.get(field,"").strip()
                if not value and action == "edit":
                    continue
                if not value or len(value)>limit:
                    raise ValueError()
                payload[field]=value
            if not payload:
                raise ValueError()
    except (KeyError,AttributeError,TypeError,ValueError):
        return JSONResponse({"detail":"任务参数无效"},status_code=400)
    target = "/api/jobs" if action == "create" else "/api/jobs/"+key
    if action in ("pause","resume","run"):
        target += "/"+action
    method = {"edit":"PATCH","delete":"DELETE"}.get(action,"POST")
    try:
        r = await CLIENT.request(method,HERMES_BASE+target,headers=HERMES_HEADERS,json=payload,timeout=15)
        _audit("schedule_action",f"action={action} id={key if action!='create' else 'new'} status={r.status_code}",request)
        if not 200 <= r.status_code < 300 or (r.content and not isinstance(r.json(),dict)):
            return JSONResponse({"detail":f"Hermes 未确认操作（HTTP {r.status_code}）"},status_code=502)
        if r.content and (r.json().get("error") or r.json().get("ok") is False):
            return JSONResponse({"detail":"Hermes 拒绝了操作"},status_code=502)
    except Exception:
        return JSONResponse({"detail":"未确认执行结果，请先查看任务状态，避免重复操作"},status_code=502)
    _task_cache.clear()
    return {"ok":True,"message":"Hermes 已接收操作"}


@app.get("/api/me")
async def me(request: Request):
    cookie = request.cookies.get(COOKIE)
    ok = _verify(cookie)
    return {"authenticated": ok, "csrf": _csrf_for(cookie) if ok and cookie else None,
            "elevated_remaining": _elevated_remaining(request) if ok else 0}


@app.post("/api/security/unlock", dependencies=[Depends(require_auth)])
async def api_security_unlock(request: Request):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    try:
        body = await request.json()
    except Exception:
        body = {}
    ip = _client_ip(request)
    fails, until = _login_fail.get("unlock:" + ip, (0, 0.0))
    if time.time() < until:
        return JSONResponse({"error": "rate_limited", "detail": "尝试过多，请稍后再试"}, status_code=429)
    if not _password_ok(str(body.get("password") or "")):
        fails += 1
        _login_fail["unlock:" + ip] = ((0, time.time() + 300) if fails >= 5 else (fails, 0.0))
        _audit("unlock_failed", f"ip={ip}", request)
        return JSONResponse({"error": "bad_password", "detail": "口令不正确"}, status_code=401)
    _login_fail.pop("unlock:" + ip, None)
    remaining = _grant_elevation(request, 600)
    _audit("unlock_ok", f"seconds={remaining}", request)
    return {"ok": True, "elevated_remaining": remaining}


@app.post("/api/security/revoke-all", dependencies=[Depends(require_auth)])
async def api_security_revoke_all(request: Request):
    global SECRET
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    try:
        body = await request.json()
    except Exception:
        body = {}
    if not _password_ok(str(body.get("password") or "")):
        _audit("revoke_all_failed", "", request)
        return JSONResponse({"error": "bad_password", "detail": "口令不正确"}, status_code=401)
    new_secret = secrets.token_hex(32)
    SECRET_FILE.write_text(new_secret)
    os.chmod(SECRET_FILE, 0o600)
    SECRET = new_secret
    ELEVATED.clear()
    _audit("revoke_all_ok", "会话签名密钥已轮换，全部历史会话失效", request)
    resp = JSONResponse({"ok": True, "detail": "全部历史会话已撤销，请重新登录"})
    resp.delete_cookie(COOKIE, path="/")
    return resp


@app.get("/api/security/status", dependencies=[Depends(require_auth)])
async def api_security_status(request: Request):
    return {"elevated_remaining": _elevated_remaining(request), "audit": _read_audit(40),
            "password_file": str(NEXUS_PASS_FILE), "https": _is_https(request)}


@app.get("/api/agents", dependencies=[Depends(require_auth)])
async def api_agents():
    tasks = await _tasks_cached()
    hermes, dsh, codex = await asyncio.gather(_agent_hermes(), _agent_dsh(), _agent_codex())
    ops = await _agent_ops(tasks)
    return {"agents": [hermes, dsh, codex, ops], "fetched_at": _now_ms()}


@app.get("/api/agents/{agent}/sessions", dependencies=[Depends(require_auth)])
async def api_sessions(agent: str, limit: int = 60):
    if agent == "hermes":
        data, err = await _hermes_sessions(limit)
    elif agent == "dsh":
        data, err = await _dsh_sessions(limit)
    else:
        return JSONResponse({"error": "unsupported_agent", "detail": "该智能体当前不支持会话列表"}, status_code=400)
    if err:
        return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
    return {"agent": agent, "sessions": data}


@app.post("/api/agents/{agent}/sessions", dependencies=[Depends(require_auth)])
async def api_create_session(agent: str, request: Request):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    try:
        body = await request.json()
    except Exception:
        body = {}
    title = str(body.get("title") or "新会话")[:60]
    if agent == "hermes":
        # Hermes 要求会话标题全局唯一；默认标题加时间戳，避免 409 invalid_title
        if not body.get("title") or title in ("新会话", "未命名", "未命名会话"):
            title = f"新会话 {time.strftime('%m-%d %H:%M:%S')}"
        sid = f"api_nexus_{int(time.time())}_{uuid.uuid4().hex[:6]}"
        data, err = await hermes_post("/api/sessions", {"id": sid, "title": title, "source": "api_server"})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        return {"agent": "hermes", "session": {"id": sid, "title": title, "agent": "hermes", "live": False}}
    if agent == "dsh":
        payload: dict[str, Any] = {"cwd": str(body.get("cwd") or "/opt/data")}
        if body.get("provider") and body.get("model"):
            payload["provider"] = str(body.get("provider"))
            payload["model"] = str(body.get("model"))
        data, err = await dsh_post("/m/api/sessions", payload)
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        sid = data.get("sessionId") or data.get("id")
        return {"agent": "dsh", "session": {"id": sid, "title": title, "agent": "dsh", "live": True, "cwd": payload["cwd"]}}
    return JSONResponse({"error": "unsupported_agent"}, status_code=400)


@app.get("/api/agents/{agent}/sessions/{sid}/messages", dependencies=[Depends(require_auth)])
async def api_messages(agent: str, sid: str, limit: int = 150):
    if agent == "hermes":
        data, err = await hermes_get(f"/api/sessions/{quote(sid, safe='')}/messages", {"limit": limit})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        rows = data.get("data") or []
        msgs, acts = project_hermes_messages(rows)
        return {"agent": agent, "session_id": sid, "messages": msgs, "activities": acts, "last_seq": None}
    if agent == "dsh":
        data, err = await dsh_get("/m/api/history", {"sessionId": sid, "limit": 200})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        events = data.get("events") or []
        msgs, acts, timeline = project_dsh_events(events)
        return {"agent": agent, "session_id": sid, "messages": msgs, "activities": acts, "timeline": timeline, "last_seq": data.get("after")}
    return JSONResponse({"error": "unsupported_agent"}, status_code=400)


async def _hermes_stream(sid: str, text: str, images: list[dict[str, Any]], route=None) -> AsyncIterator[str]:
    if images:
        content: Any = [{"type": "text", "text": text or "请查看图片"}]
        for im in images:
            content.append({"type": "image_url", "image_url": {"url": f"data:{im.get('mediaType','image/png')};base64,{im.get('data','')}"}})
        message: Any = content
    else:
        message = text
    payload = {"message": message, **(route or {})}
    url = f"{HERMES_BASE}/api/sessions/{quote(sid, safe='')}/chat/stream"
    try:
        async with SSE_CLIENT.stream("POST", url, json=payload,
                                     headers={**HERMES_HEADERS, "Accept": "text/event-stream"}) as r:
            if r.status_code >= 400:
                body = await r.aread()
                yield _sse({"type": "error", "message": f"Hermes 拒绝请求（HTTP {r.status_code}）：{body.decode('utf-8', 'replace')[:200]}"})
                return
            event = ""
            final_text = ""
            yield _sse({"type": "status", "stage": "正在思考…"})
            async for line in r.aiter_lines():
                if line.startswith(":"):
                    continue
                if line.startswith("event:"):
                    event = line[6:].strip()
                    continue
                if not line.startswith("data:"):
                    continue
                try:
                    data = json.loads(line[5:].strip() or "{}")
                except Exception:
                    continue
                if event == "run.started":
                    rid = data.get("run_id")
                    if rid:
                        _active_runs[sid] = rid
                    if f"hermes:{sid}" not in _last_task_snap:
                        await _emit_event("task.created", "hermes", sid, {"title": "Hermes 会话", "stage": "开始执行", "source": "chat/stream"})
                    await _emit_event("task.stage", "hermes", sid, {"stage": "正在思考…", "source": "run.started"})
                    yield _sse({"type": "status", "stage": "正在思考…"})
                elif event == "assistant.delta":
                    yield _sse({"type": "delta", "text": data.get("delta") or ""})
                elif event == "assistant.commentary":
                    t = data.get("text")
                    if t:
                        yield _sse({"type": "delta", "text": t})
                elif event in ("tool.started", "tool.completed", "tool.failed"):
                    tname = data.get("tool_name") or "工具"
                    await _emit_event("task.tool", "hermes", sid, {"phase": event.split(".")[-1], "name": tname,
                                                                   "call_id": data.get("tool_call_id") or data.get("call_id"),
                                                                   "source": "chat/stream"})
                    yield _sse({"type": "tool", "phase": event.split(".")[-1], "name": tname})
                elif event == "tool.progress":
                    yield _sse({"type": "status", "stage": f"工具执行中 · {data.get('tool_name') or ''}".strip(" ·")})
                elif event in ("approval.requested", "question.requested"):
                    yield _sse({"type": "status", "stage": "Hermes 等待你确认（请在 Hermes 客户端处理）"})
                elif event == "assistant.completed":
                    final_text = data.get("content") or final_text
                    if final_text:
                        await _emit_event("task.deliverable", "hermes", sid, {"name": "回复", "text": final_text[:4000], "source": "assistant.completed"})
                    yield _sse({"type": "status", "stage": "Hermes 完成回复"})
                elif event == "error":
                    yield _sse({"type": "error", "message": data.get("message") or "Hermes 运行失败"})
                elif event == "done":
                    break
            if f"hermes:{sid}" not in _cancel_requested:
                await _emit_event("task.completed", "hermes", sid, {"title": "Hermes 会话", "evidence": "Hermes 本轮完成", "source": "chat/stream"})
            yield _sse({"type": "done", "text": final_text, "session_id": sid})
    except asyncio.CancelledError:
        raise
    except Exception as exc:  # noqa: BLE001
        yield _sse({"type": "error", "message": f"Hermes 连接中断：{type(exc).__name__}"})
    finally:
        _active_runs.pop(sid, None)


def _dsh_rpc_reason(exc: Exception) -> str:
    msg = str(exc).strip() or type(exc).__name__
    return f"{type(exc).__name__}: {msg}"[:240]


async def _dsh_rpc_fallback_notice(sid: str, stage: str, reason: str) -> None:
    """官方 RPC 降级时同时写日志和任务事件，明确标注不是增量流。"""
    DSH_RPC_LOG.warning("DSH official RPC fallback (%s) sid=%s: %s", stage, sid, reason)
    await _emit_event("task.notice", "dsh", sid, {
        "kind": "rpc_fallback",
        "stage": stage,
        "reason": reason,
        "transport": "mobile_api_poll",
        "source": "dsh_rpc",
    })


async def _dsh_stream_poll(
    sid: str,
    text: str,
    images: list[dict[str, Any]],
    *,
    send: bool = True,
    initial_seen: int = 0,
    accumulated: str = "",
    final_text: str = "",
    started: float | None = None,
    fallback_reason: str | None = None,
) -> AsyncIterator[str]:
    """现有 /m/api/history 轮询路径；保留为官方 RPC 失败时的真实降级。"""
    if send:
        base_data, base_err = await dsh_get("/m/api/history", {"sessionId": sid, "limit": 1})
        base = (base_data or {}).get("after") or 0
        payload: dict[str, Any] = {"sessionId": sid, "text": text, "requestId": uuid.uuid4().hex[:16]}
        if images:
            payload["images"] = [{"data": im.get("data"), "mediaType": im.get("mediaType", "image/png"),
                                  **({"name": im.get("name")} if im.get("name") else {})} for im in images]
        sent, err = await dsh_post("/m/api/send", payload)
        if err:
            yield _sse({"type": "error", "message": f"DSH 发送失败：{err}"})
            return
        yield _sse({"type": "status", "stage": "DSH 已接单", "source": "mobile_api_poll"})
        if sent.get("mode") == "followup" and sent.get("note") == "agent-idle-followup":
            pass
        seen = base
        meta: dict[str, Any] = {"type": "meta", "message_id": sent.get("messageId"), "mode": sent.get("mode"),
                                "transport": "mobile_api_poll"}
        if fallback_reason:
            meta.update({"fallback": True, "fallback_reason": fallback_reason})
        yield _sse(meta)
    else:
        seen = int(initial_seen or 0)
    started = started or time.time()
    last_ping = time.time()
    completed = False
    while time.time() - started < 600:
        await asyncio.sleep(0.7)
        data, e = await dsh_get("/m/api/history", {"sessionId": sid, "after": seen, "limit": 100}, timeout=8.0)
        if e:
            if time.time() - last_ping > 5:
                yield ": ping\n\n"
                last_ping = time.time()
            continue
        events = data.get("events") or []
        for ev in events:
            seq = ev.get("seq") or 0
            if seq <= seen:
                continue
            seen = seq
            et = ev.get("type")
            d = ev.get("data") or {}
            if et == "assistant/message":
                t = d.get("text") or ""
                if t:
                    final_text = t
                    if not accumulated:
                        yield _sse({"type": "delta", "text": t, "source": "mobile_api_poll.event.assistant_message"})
                        accumulated += t
                    elif t.startswith(accumulated):
                        rest = t[len(accumulated):]
                        if rest:
                            yield _sse({"type": "delta", "text": rest, "source": "mobile_api_poll.event.assistant_message"})
                            accumulated += rest
            elif et == "tool/call":
                name = d.get("name") or d.get("toolName") or "工具"
                yield _sse({"type": "tool", "phase": "started", "name": name, "source": "mobile_api_poll"})
            elif et == "tool/result":
                name = d.get("name") or d.get("toolName") or "工具"
                yield _sse({"type": "tool", "phase": "completed", "name": name, "source": "mobile_api_poll"})
            elif et == "turn/start":
                yield _sse({"type": "status", "stage": "DSH 正在执行", "source": "mobile_api_poll"})
            elif et == "turn/end":
                completed = True
            elif et == "todo/write":
                yield _sse({"type": "status", "stage": "DSH 更新了任务清单", "source": "mobile_api_poll"})
        if completed:
            break
        if time.time() - last_ping > 5:
            yield ": ping\n\n"
            last_ping = time.time()
    if completed:
        yield _sse({"type": "done", "text": final_text or accumulated, "session_id": sid,
                    "transport": "mobile_api_poll"})
    else:
        yield _sse({"type": "error", "message": "等待 DSH 完成超时（任务仍在服务器端继续执行，可稍后回到会话查看）"})


async def _dsh_stream(sid: str, text: str, images: list[dict[str, Any]]) -> AsyncIterator[str]:
    """DSH 对话流：优先官方 RPC session/follow + assistant-stream 增量；失败降级轮询。"""
    if not DSH_RPC_ENABLED:
        async for chunk in _dsh_stream_poll(sid, text, images):
            yield chunk
        return
    if DshRpcClient is None or DshFollow is None or translate_follow_frame is None:
        reason = f"adapter import failed: {_DSH_RPC_IMPORT_ERR}"
        await _dsh_rpc_fallback_notice(sid, "import", reason)
        yield _sse({"type": "status", "stage": "DSH 官方 RPC 不可用，降级轮询", "source": "fallback"})
        async for chunk in _dsh_stream_poll(sid, text, images, fallback_reason=reason):
            yield chunk
        return

    request_id = uuid.uuid4().hex
    client = DshRpcClient(DSH_BASE, DSH_RPC_LAUNCH_LOG)
    follow = None
    accepted = False
    started = time.time()
    seen = 0
    accumulated = ""
    final_text = ""
    streamed_any = False
    durable_delta = False
    completed = False
    try:
        try:
            await client.connect()
            follow = await DshFollow.open(client, sid)
        except Exception as exc:  # noqa: BLE001
            reason = _dsh_rpc_reason(exc)
            await _dsh_rpc_fallback_notice(sid, "connect", reason)
            yield _sse({"type": "status", "stage": "DSH 增量流不可用，降级轮询", "source": "fallback"})
            async for chunk in _dsh_stream_poll(sid, text, images, fallback_reason=reason):
                yield chunk
            return
        seen = follow.cursor
        try:
            await follow.prompt(request_id, text, images)
            accepted = True
        except Exception as exc:  # noqa: BLE001
            reason = _dsh_rpc_reason(exc)
            await _dsh_rpc_fallback_notice(sid, "prompt", reason)
            yield _sse({"type": "status", "stage": "DSH 增量流发送失败，降级轮询", "source": "fallback"})
            async for chunk in _dsh_stream_poll(sid, text, images, fallback_reason=reason):
                yield chunk
            return
        yield _sse({"type": "status", "stage": "DSH 已接单", "source": "dsh_rpc"})
        yield _sse({"type": "meta", "request_id": request_id, "mode": "queue",
                    "transport": "dsh_rpc", "source": "dsh_rpc"})
        last_ping = time.time()
        last_status = ""
        rpc_failed: str | None = None
        while time.time() - started < 600:
            try:
                frame = await follow.recv(timeout=1.0)
            except asyncio.TimeoutError:
                if time.time() - last_ping > 5:
                    yield ": ping\n\n"
                    last_ping = time.time()
                continue
            except Exception as exc:  # noqa: BLE001
                rpc_failed = _dsh_rpc_reason(exc)
                break
            ftype = frame.get("type")
            if ftype == "error":
                err = frame.get("error") if isinstance(frame.get("error"), dict) else {}
                rpc_failed = f"{err.get('code') or 'unknown'}: {err.get('message') or 'stream failed'}"
                break
            if ftype == "end":
                rpc_failed = "session/follow stream ended before turn/end"
                break
            if ftype != "item":
                continue
            value = frame.get("value")
            if isinstance(value, dict) and value.get("type") == "event":
                ev = value.get("event") if isinstance(value.get("event"), dict) else {}
                seq = ev.get("seq")
                if isinstance(seq, int) and seq > seen:
                    seen = seq
            for norm in translate_follow_frame(value):
                nt = norm.get("type")
                if nt == "delta":
                    t = norm.get("text") or ""
                    if t:
                        accumulated += t
                        streamed_any = True
                        last_status = ""
                        yield _sse(norm)
                elif nt == "assistant_message":
                    t = norm.get("text") or ""
                    if t:
                        final_text = t
                        if not streamed_any and not durable_delta:
                            durable_delta = True
                            yield _sse({"type": "delta", "text": t, "source": "dsh_rpc.event.assistant_message"})
                            accumulated += t
                elif nt == "tool":
                    last_status = ""
                    yield _sse({"type": "tool", "phase": norm.get("phase"), "name": norm.get("name"),
                                "source": "dsh_rpc"})
                elif nt == "status":
                    stage = str(norm.get("stage") or "")
                    if stage and stage == last_status:
                        continue
                    last_status = stage
                    yield _sse(norm)
                elif nt == "turn_end":
                    completed = True
                    break
            if completed:
                break
            if time.time() - last_ping > 5:
                yield ": ping\n\n"
                last_ping = time.time()
        if completed:
            yield _sse({"type": "done", "text": final_text or accumulated, "session_id": sid,
                        "transport": "dsh_rpc"})
            return
        if rpc_failed:
            await _dsh_rpc_fallback_notice(sid, "stream", rpc_failed)
            yield _sse({"type": "status", "stage": "DSH 增量流中断，降级轮询", "source": "fallback"})
            async for chunk in _dsh_stream_poll(
                sid, text, images, send=False, initial_seen=seen,
                accumulated=accumulated, final_text=final_text,
                started=started, fallback_reason=rpc_failed,
            ):
                yield chunk
            return
        yield _sse({"type": "error", "message": "等待 DSH 完成超时（任务仍在服务器端继续执行，可稍后回到会话查看）"})
    except asyncio.CancelledError:
        raise
    except Exception as exc:  # noqa: BLE001
        reason = _dsh_rpc_reason(exc)
        if accepted:
            await _dsh_rpc_fallback_notice(sid, "stream", reason)
            yield _sse({"type": "status", "stage": "DSH 增量流异常，降级轮询", "source": "fallback"})
            async for chunk in _dsh_stream_poll(
                sid, text, images, send=False, initial_seen=seen,
                accumulated=accumulated, final_text=final_text,
                started=started, fallback_reason=reason,
            ):
                yield chunk
        else:
            await _dsh_rpc_fallback_notice(sid, "connect", reason)
            yield _sse({"type": "status", "stage": "DSH 增量流不可用，降级轮询", "source": "fallback"})
            async for chunk in _dsh_stream_poll(sid, text, images, fallback_reason=reason):
                yield chunk
    finally:
        if follow is not None:
            await follow.close()
        else:
            await client.close()


# Synthesis only. No microphone uploads or end-to-end audio model.
_tts_slots = asyncio.Semaphore(2)
_tts_usage = []

_TTS_V3_RESOURCES = ("seed-tts-3.0","doubao-seed-tts-3.0")
_TTS_V3_MODEL = "doubao-seed-tts-3.0"
_TTS_V3_URL = "https://voice.cn-beijing.volces.com/api/v3/text-to-speech/{speaker}/streaming"

def _voice_settings():
    key = os.getenv("NEXUS_TTS_KEY","").strip()
    app_id = os.getenv("NEXUS_TTS_APP_ID","").strip()
    token = os.getenv("NEXUS_TTS_ACCESS","").strip()
    resource = os.getenv("NEXUS_TTS_RESOURCE","seed-tts-1.0").strip() or "seed-tts-1.0"
    default_speaker = ("multi_female_tuanzi_v3_uranus_bigtts"
                       if resource in _TTS_V3_RESOURCES
                       else "zh_female_shuangkuaisisi_moon_bigtts")
    speaker = os.getenv("NEXUS_TTS_SPEAKER",default_speaker).strip() or default_speaker
    if resource in _TTS_V3_RESOURCES:
        headers = {"X-Api-Key":key} if key else {}
        return headers,speaker,resource
    headers = {"X-Api-Resource-Id":resource,"X-Api-Request-Id":str(uuid.uuid4())}
    if key:
        headers["X-Api-Key"] = key
    elif app_id and token:
        headers.update({"X-Api-App-Id":app_id,"X-Api-Access-Key":token})
    else:
        return {},speaker,resource
    return headers,speaker,resource


@app.get("/api/nexus/speech",dependencies=[Depends(require_auth)])
async def speech_config():
    headers,speaker,resource = _voice_settings()
    return {"configured":bool(headers),"speaker":speaker,"resource":resource}


@app.post("/api/nexus/speech",dependencies=[Depends(require_auth)])
async def speech(request:Request):
    if not _origin_ok(request):
        return JSONResponse({"detail":"来源校验失败"},status_code=403)
    try:
        line = (await request.json()).get("text")
        if not isinstance(line,str) or not line.strip() or len(line)>600:
            raise ValueError()
    except (AttributeError,ValueError):
        return JSONResponse({"detail":"语音片段为空或过长"},status_code=400)
    headers,speaker,resource = _voice_settings()
    if not headers:
        return JSONResponse({"detail":"尚未配置豆包语音合成授权"},status_code=503)
    now = time.monotonic()
    _tts_usage[:] = [(t,n) for t,n in _tts_usage if now-t<60]
    if sum(n for t,n in _tts_usage)+len(line)>3600 or len(_tts_usage)>=90:
        return JSONResponse({"detail":"朗读过于频繁，稍后再试"},status_code=429)
    _tts_usage.append((now,len(line)))
    try:
        async with _tts_slots, httpx.AsyncClient(timeout=18,trust_env=False) as c:
            if resource in _TTS_V3_RESOURCES:
                payload = {"text":line,"model_id":_TTS_V3_MODEL,"enable_subtitle":False,
                           "output_format":{"format":"mp3","sample_rate":24000,"bit_rate":64000}}
                async with c.stream("POST",_TTS_V3_URL.format(speaker=quote(speaker,safe="")),
                                    headers=headers,json=payload) as response:
                    response.raise_for_status()
                    result = bytearray()
                    async for row in response.aiter_lines():
                        if not row.strip():
                            continue
                        event = json.loads(row)
                        kind = event.get("event")
                        if kind == "error":
                            raise ValueError()
                        if kind == "audio" and event.get("audio"):
                            result.extend(base64.b64decode(event["audio"],validate=True))
                            if len(result)>6000000:
                                raise ValueError()
                        if kind == "final" and result:
                            return Response(bytes(result),media_type="audio/mpeg",headers={"Cache-Control":"no-store"})
                    if result:
                        return Response(bytes(result),media_type="audio/mpeg",headers={"Cache-Control":"no-store"})
            else:
                payload = {"user":{"uid":"nexus"},"req_params":{"text":line,"speaker":speaker,
                            "audio_params":{"format":"mp3","sample_rate":24000}}}
                async with c.stream("POST","https://openspeech.bytedance.com/api/v3/tts/unidirectional",
                                    headers=headers,json=payload) as response:
                    response.raise_for_status()
                    result = bytearray()
                    async for row in response.aiter_lines():
                        if not row.strip():
                            continue
                        event = json.loads(row.removeprefix("data:").strip())
                        if event.get("code") not in (0,20000000):
                            raise ValueError()
                        if event.get("data"):
                            result.extend(base64.b64decode(event["data"],validate=True))
                        if len(result)>6000000:
                            raise ValueError()
                        if event["code"]==20000000 and result:
                            return Response(bytes(result),media_type="audio/mpeg",headers={"Cache-Control":"no-store"})
    except (httpx.HTTPError,ValueError,TypeError,AttributeError):
        pass
    return JSONResponse({"detail":"豆包合成失败，请核对语音授权、音色和字符额度"},status_code=502)


def _dot_route(body, service):
    from providers_api import levels
    pid, name, effort = (body.get(k,"") for k in ("provider","model","effort"))
    if not all(isinstance(x,str) for x in (pid,name,effort)) or not name:
        raise ValueError("模型参数错误")
    source = service.get_provider_public(pid) if service else None
    if not source or not source.get("configured") or not source.get("enabled",True) or name not in source.get("models",[]):
        raise ValueError("该模型未配置或已停用")
    aliases = {"hunyuan":"tokenhub","doubao":"ark","grok":"xai"}
    route = {"model":name,"provider":aliases.get(pid,pid),"require_model_lock":True}
    if effort:
        if effort not in levels(pid,name):
            raise ValueError("推理强度不可用")
        route["model_options"]={"reasoning":({"enabled":False} if effort in ("none","no_think") else {"enabled":True,"effort":effort})}
    return route


@app.post("/api/agents/hermes/sessions/{sid}/routed-message", dependencies=[Depends(require_auth)])
async def routed_dot(sid:str, request:Request):
    return await _send_impl("hermes",sid,request,routed=True)


@app.post("/api/agents/{agent}/sessions/{sid}/message", dependencies=[Depends(require_auth)])
async def api_send(agent: str, sid: str, request: Request):
    return await _send_impl(agent,sid,request)


async def _send_impl(agent: str, sid: str, request: Request,routed=False):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    try:
        body = await request.json()
    except Exception:
        body = {}
    text = str(body.get("text") or "").strip()
    images = body.get("images") if isinstance(body.get("images"), list) else []
    cleaned = []
    for im in images[:4]:
        if isinstance(im, dict) and isinstance(im.get("data"), str) and im["data"]:
            data = im["data"]
            if "," in data and data.startswith("data:"):
                data = data.split(",", 1)[1]
            if len(data) > 8 * 1024 * 1024:
                return JSONResponse({"error": "image_too_large", "detail": "单张图片不能超过 8MB"}, status_code=413)
            cleaned.append({"data": data, "mediaType": str(im.get("mediaType") or "image/png"), "name": str(im.get("name") or "image")})
    if not text and not cleaned:
        return JSONResponse({"error": "empty", "detail": "消息不能为空"}, status_code=400)
    if len(text) > 20000:
        return JSONResponse({"error": "too_long", "detail": "消息超过 2 万字上限"}, status_code=413)

    if agent == "hermes":
        if routed:
            try:
                route = _dot_route(body,getattr(_providers_router,"providers_service",None))
            except ValueError as e:
                return JSONResponse({"detail":str(e)},status_code=400)
            # Require a confirmed runtime lock before the first token. Older Hermes versions
            # must fail closed instead of silently falling back to their configured default.
            ack, err = await hermes_post(f"/api/sessions/{quote(sid,safe='')}/model",route)
            runtime = (ack or {}).get("runtime") or {}
            if err or runtime.get("model_lock")!="accepted" or runtime.get("model")!=route["model"] or runtime.get("provider")!=route["provider"]:
                return JSONResponse({"detail":"Hermes 未确认所选模型，请检查版本和路由配置"},status_code=409)
            gen = _hermes_stream(sid,text,cleaned,route)
        else:
            gen = _hermes_stream(sid,text,cleaned)
    elif agent == "dsh":
        gen = _dsh_stream(sid, text, cleaned)
    else:
        return JSONResponse({"error": "unsupported_agent", "detail": "该智能体当前不可对话"}, status_code=400)
    return StreamingResponse(gen, media_type="text/event-stream", headers={
        "Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no", "Connection": "keep-alive",
    })


@app.post("/api/agents/{agent}/sessions/{sid}/stop", dependencies=[Depends(require_auth)])
async def api_stop(agent: str, sid: str, request: Request):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    if agent == "dsh":
        data, err = await dsh_post("/m/api/sessions/stop", {"sessionId": sid})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        _cancel_requested.add(f"dsh:{sid}")
        await _emit_event("task.cancelled", "dsh", sid, {"reason": "user_requested_stop", "source": "/m/api/sessions/stop"})
        return {"ok": True}
    if agent == "hermes":
        run_id = _active_runs.get(sid)
        if not run_id:
            return JSONResponse({"error": "not_running", "detail": "当前没有可停止的 Hermes 运行（可能已完成）"}, status_code=409)
        data, err = await hermes_post(f"/v1/runs/{quote(run_id, safe='')}/stop", {})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        _cancel_requested.add(f"hermes:{sid}")
        await _emit_event("task.cancelled", "hermes", sid, {"reason": "user_requested_stop", "source": "/v1/runs/{run_id}/stop"})
        return {"ok": True}
    return JSONResponse({"error": "unsupported_agent"}, status_code=400)


@app.get("/api/tasks", dependencies=[Depends(require_auth)])
async def api_tasks(force: bool = False):
    return await _tasks_cached(force=force)



def _journal_append_detail(agent: str, tid: str, snap: dict[str, Any]) -> None:
    key = f"detail:{agent}:{tid}"
    sig = json.dumps(snap, sort_keys=True, ensure_ascii=False)
    if _journal_seen.get(key) == sig:
        return
    _journal_seen[key] = sig
    try:
        rec = {"ts": _now_ms(), "agent": agent, "id": tid, "kind": "detail", **snap}
        with open(TASK_JOURNAL, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        os.chmod(TASK_JOURNAL, 0o600)
    except Exception:
        pass


@app.get("/api/tasks/{agent}/{tid}", dependencies=[Depends(require_auth)])
async def api_task_detail(agent: str, tid: str, kind: str = "session"):
    if agent == "dsh":
        s_task = asyncio.create_task(_dsh_sessions(120))
        h_task = asyncio.create_task(dsh_get("/m/api/history", {"sessionId": tid, "limit": 200}))
        j_task = asyncio.create_task(dsh_get("/m/api/jobs", {"sessionId": tid})) if kind == "session" else None
        t_task = asyncio.create_task(dsh_get("/m/api/todos", {"sessionId": tid})) if kind == "session" else None
        u_task = asyncio.create_task(dsh_get("/m/api/usage", {"sessionId": tid})) if kind == "session" else None
        g_task = asyncio.create_task(dsh_get("/m/api/goal", {"sessionId": tid})) if kind == "session" else None
        sa_task = asyncio.create_task(dsh_get("/m/api/subagents", {"parentSessionId": tid})) if kind == "session" else None
        s_data, _ = await s_task
        h_data, h_err = await h_task
        jobs = await j_task if j_task else (None, None)
        todos = await t_task if t_task else (None, None)
        usage = await u_task if u_task else (None, None)
        goal = await g_task if g_task else (None, None)
        subagents = await sa_task if sa_task else (None, None)
        session = next((s for s in s_data if s["id"] == tid), None)
        if h_err:
            return JSONResponse({"error": "upstream_error", "detail": h_err}, status_code=502)
        events = (h_data or {}).get("events") or []
        _msgs, acts, timeline = project_dsh_events(events)
        todo_list = (todos[0] or {}).get("todos") if todos and not todos[1] else None
        job_list = (jobs[0] or {}).get("jobs") if jobs and not jobs[1] else None
        usage_obj = (usage[0] or {}).get("usage") if usage and not usage[1] else None
        goal_obj = (goal[0] or {}).get("goal") if goal and not goal[1] else None
        sub_list = None
        if subagents and not subagents[1]:
            raw = subagents[0] or {}
            sub_list = raw.get("subagents") or raw.get("agents") or raw.get("items") or []
        # 当前工具：工具调用尚未配对结果
        open_calls: dict[str, str] = {}
        for ev in events:
            et = ev.get("type")
            d0 = ev.get("data") or {}
            cid = str(d0.get("callId") or d0.get("toolCallId") or d0.get("id") or d0.get("name") or "tool")
            if et == "tool/call":
                open_calls[cid] = d0.get("name") or d0.get("toolName") or "工具"
            elif et == "tool/result":
                open_calls.pop(cid, None)
        completed = []
        if todo_list:
            completed += [{"label": str(t.get("content") or t.get("title") or ""), "kind": "todo"} for t in todo_list if isinstance(t, dict) and t.get("status") == "completed"]
        for tl in timeline:
            if tl.get("type") == "tool" and tl.get("label", "").startswith("工具完成"):
                completed.append({"label": tl.get("label"), "ts": tl.get("ts")})
        completed = completed[-12:]
        blockers = []
        for ev in events:
            if ev.get("type") in ("approval/request", "request/approval", "request/question"):
                blockers.append({"kind": "approval", "label": "等待审批/用户输入", "ts": ev.get("time")})
        for j in job_list or []:
            if isinstance(j, dict) and j.get("status") in ("failed", "error", "cancelled"):
                blockers.append({"kind": "job", "label": f"后台作业 {j.get('label') or j.get('kind')}：{j.get('status')}", "ts": j.get("finishedAt")})
        last_assistant = None
        for ev in reversed(events):
            if ev.get("type") == "assistant/message" and (ev.get("data") or {}).get("text"):
                last_assistant = {"text": (ev.get("data") or {}).get("text"), "ts": ev.get("time"), "seq": ev.get("seq")}
                break
        last_turn_end = None
        for ev in reversed(events):
            if ev.get("type") == "turn/end":
                last_turn_end = ev
                break
        started_at = (session or {}).get("created_at")
        now = _now_ms()
        running = bool((session or {}).get("live"))
        blockers = blockers[-6:]
        deliverables = []
        if last_assistant and last_turn_end and (last_assistant.get("seq") or 0) < (last_turn_end.get("seq") or 0):
            deliverables.append({"type": "message", "name": "最终回复", "text": last_assistant["text"][:4000], "ts": last_assistant.get("ts")})
        protocol = {
            "goal": (goal_obj.get("title") if isinstance(goal_obj, dict) else None) or (session or {}).get("title") or "DSH 任务",
            "goal_detail": goal_obj if isinstance(goal_obj, dict) else None,
            "stage": ("执行中" if running else ("已完成" if last_turn_end and (last_turn_end.get("data") or {}).get("reason", {}).get("kind") == "completed" else ("已结束" if last_turn_end else "等待中"))),
            "current_tools": [{"name": v} for v in open_calls.values()],
            "completed": completed, "blockers": blockers,
            "subtasks": sub_list or [], "jobs": job_list or [],
            "started_at": started_at, "elapsed_sec": max(0, int((now - (started_at or now)) / 1000)) if running else None,
            "tokens": usage_obj, "cost": None,
            "deliverables": deliverables, "last_output": last_assistant,
            "timeline_count": len(timeline), "source": "DSH /m/api/history + jobs + todos + usage + goal",
        }
        _journal_append_detail("dsh", tid, {"title": (session or {}).get("title"), "stage": protocol["stage"], "deliverables": len(deliverables)})
        return {
            "agent": "dsh", "id": tid, "title": (session or {}).get("title") or "DSH 任务",
            "session": session, "timeline": timeline, "activities": acts,
            "jobs": job_list, "todos": todo_list, "protocol": protocol,
            "fetched_at": now,
        }
    if agent == "hermes":
        if kind == "job":
            j_data, j_err = await hermes_get("/api/jobs")
            job = next((j for j in (j_data or {}).get("jobs") or [] if j.get("id") == tid), None)
            if not job:
                return JSONResponse({"error": "not_found", "detail": "未找到该定时任务"}, status_code=404)
            return {"agent": "hermes", "id": tid, "kind": "job", "title": job.get("name"), "job": _hermes_job_view(job),
                    "timeline": [], "activities": [], "fetched_at": _now_ms()}
        m_task = asyncio.create_task(hermes_get(f"/api/sessions/{quote(tid, safe='')}/messages", {"limit": 200}))
        s_task = asyncio.create_task(_hermes_sessions(120))
        m_data, m_err = await m_task
        s_list, _ = await s_task
        if m_err:
            return JSONResponse({"error": "upstream_error", "detail": m_err}, status_code=502)
        msgs, acts = project_hermes_messages(m_data.get("data") or [])
        session = next((s for s in s_list if s["id"] == tid), None)
        timeline = []
        for m in msgs:
            timeline.append({"type": "user" if m["role"] == "user" else "assistant",
                             "label": "收到指令" if m["role"] == "user" else "回复",
                             "text": m["text"][:300], "ts": m["ts"]})
        now = _now_ms()
        live = bool((session or {}).get("live"))
        last_assistant = next((m for m in reversed(msgs) if m["role"] == "assistant"), None)
        completed = [{"label": f"{a.get('name')} · 工具完成", "ts": a.get("ts")} for a in acts if a.get("type") == "tool/result"][-10:]
        started_at = (session or {}).get("created_at")
        tokens = {"inputTokens": None, "outputTokens": None, "total": (session or {}).get("tokens"), "messages": (session or {}).get("message_count")}
        protocol = {
            "goal": (session or {}).get("title") or "Hermes 任务", "goal_detail": None,
            "stage": "运行中" if live else ("已完成" if msgs else "无消息"),
            "current_tools": [], "completed": completed, "blockers": [], "subtasks": [], "jobs": [],
            "started_at": started_at, "elapsed_sec": max(0, int((now - (started_at or now)) / 1000)) if live else None,
            "tokens": tokens, "cost": (session or {}).get("cost") if session else None,
            "deliverables": ([{"type": "message", "name": "最终回复", "text": last_assistant["text"][:4000], "ts": last_assistant.get("ts")}] if last_assistant and not live else []),
            "last_output": last_assistant if last_assistant else None,
            "timeline_count": len(timeline), "source": "Hermes API Server /api/sessions + messages + jobs",
        }
        _journal_append_detail("hermes", tid, {"title": (session or {}).get("title"), "stage": protocol["stage"], "deliverables": len(protocol["deliverables"])})
        return {"agent": "hermes", "id": tid, "kind": "session", "title": (session or {}).get("title") or "Hermes 任务",
                "session": session, "timeline": timeline[-120:], "activities": acts, "protocol": protocol, "fetched_at": now}
    return JSONResponse({"error": "unsupported_agent"}, status_code=400)

@app.get("/api/devices", dependencies=[Depends(require_auth)])
async def api_devices(force: bool = False):
    return await _build_devices(force=force)


@app.get("/api/ops", dependencies=[Depends(require_auth)])
async def api_ops():
    return await _build_ops()


@app.get("/api/notifications", dependencies=[Depends(require_auth)])
async def api_notifications():
    return await _build_notifications()


@app.post("/api/notifications/read", dependencies=[Depends(require_auth)])
async def api_notifications_read(request: Request):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    try:
        body = await request.json()
    except Exception:
        body = {}
    ids = [str(x) for x in (body.get("ids") or []) if isinstance(x, (str, int))][:500]
    if body.get("all"):
        all_ids = [i["id"] for i in (await _build_notifications()).get("items") or [] if i.get("id")]
        ids = list(set(ids) | set(all_ids))
    read_ids = set(_load_json(READ_FILE, []))
    read_ids.update(ids)
    _save_json(READ_FILE, list(read_ids)[-2000:])
    return {"ok": True, "read": len(ids)}



# ---------------------------------------------------------------------------
# v0.2 新接口：安全/设备控制/工程/AIOps/语音
# ---------------------------------------------------------------------------
DEVICE_ACTIONS: dict[str, dict[str, list[str]]] = {
    "mitv": {"status": ["status"], "volume_up": ["volume", "up"], "volume_down": ["volume", "down"], "open_mitvhub": ["open-mitvhub"]},
}


@app.post("/api/devices/{device}/action", dependencies=[Depends(require_auth)])
async def api_device_action(device: str, request: Request):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    guard = _require_elevated(request)
    if guard is not None:
        return guard
    try:
        body = await request.json()
    except Exception:
        body = {}
    action = str(body.get("action") or "")
    args = DEVICE_ACTIONS.get(device, {}).get(action)
    if not args:
        return JSONResponse({"error": "action_not_allowed", "detail": "该设备动作不在服务端白名单中"}, status_code=403)
    script = "/opt/data/mitvcinema/tv_cloud.py"
    if device == "mitv" and not Path(script).exists():
        return JSONResponse({"error": "bridge_missing", "detail": "MiTV 云桥脚本不存在"}, status_code=503)
    rc, out, err = await run_cmd(["python3", script, *args], timeout=22.0)
    last = (out or "").strip().splitlines()[-1] if (out or "").strip() else ""
    try:
        data = json.loads(last) if last else {}
    except Exception:
        data = {}
    ok = bool(data.get("ok"))
    _audit("device_action", f"device={device} action={action} ok={ok}", request)
    if not ok:
        return JSONResponse({"error": "action_failed", "detail": data.get("error") or (err.strip()[:160] if err else "设备无响应"), "device": device, "action": action}, status_code=502)
    return {"ok": True, "device": device, "action": action, "result": data.get("result"), "audit": "recorded"}


@app.get("/api/security/audit", dependencies=[Depends(require_auth)])
async def api_audit(limit: int = 40):
    return {"items": _read_audit(limit), "source": str(AUDIT_FILE)}


@app.get("/api/projects", dependencies=[Depends(require_auth)])
async def api_projects(force: bool = False):
    return await _build_projects(force=force)


@app.get("/api/projects/{pid}", dependencies=[Depends(require_auth)])
async def api_project_detail(pid: str):
    d = await _project_detail(pid)
    if d.get("error") == "not_found":
        return JSONResponse({"error": "not_found", "detail": "未找到该项目编号"}, status_code=404)
    return d


@app.get("/api/aiops", dependencies=[Depends(require_auth)])
async def api_aiops():
    return await _probe_aiops()


@app.get("/api/certificates", dependencies=[Depends(require_auth)])
async def api_certs():
    return await _probe_certs()


@app.get("/api/voice", dependencies=[Depends(require_auth)])
async def api_voice():
    return await _probe_voice()



def _read_version_info() -> dict[str, Any]:
    f = RELEASES_DIR / "version.json"
    if f.exists():
        try:
            return json.loads(f.read_text(encoding="utf-8"))
        except Exception:
            pass
    return {"latest": "0.3.0", "available": False, "current": "0.3.0-dev", "notes": ["IPA 尚未发布；当前为源码与协议阶段"],
            "ipa_url": None, "sha256": None, "published_at": None, "min_ios": "16.0"}


@app.get("/api/version", dependencies=[Depends(require_auth)])
async def api_version():
    d = _read_version_info()
    d["source"] = str(RELEASES_DIR / "version.json")
    d["checked_at"] = _now_ms()
    d.setdefault("min_ios", "16.0")
    return d


@app.get("/api/core/snapshot", dependencies=[Depends(require_auth)])
async def api_core_snapshot():
    """所有终端共享的统一快照：同源数据、同源事件，不另存第二份状态。"""
    async def _providers_data():
        try:
            svc = getattr(_providers_router, "providers_service", None) if _providers_router is not None else None
            if svc is None:
                return []
            return await asyncio.to_thread(svc.list_providers, trigger_refresh=False)
        except Exception:
            return []

    async def _dot_data():
        try:
            return await asyncio.to_thread(_read_dot_status_sync)
        except Exception:
            return {"online": False, "agent": "hermes", "session_id": None, "session_title": None,
                    "memory": {"files": [], "updated_at": None}}

    async def _projects_v2():
        try:
            from projects_tasks_api import projects_payload as _pp
            return await asyncio.to_thread(_pp)
        except Exception:
            return {"projects": [], "fetched_at": _now_ms()}

    async def _devices_data():
        try:
            return await _build_devices()
        except Exception:
            return {"devices": []}

    async def _attention_data():
        try:
            from device_ops_api import attention as _att
            return await _att(_v04_notifications_for_dot)
        except Exception:
            return {"items": [], "count": 0, "quiet": True}

    async def _ops_summary():
        try:
            from device_ops_api import ops_incidents as _oi
            r = await _oi()
            return {"ok": r.get("ok", True), "open_incidents": len([i for i in r.get("incidents") or [] if i.get("status") != "resolved"]),
                    "workflows_blocked": len([w for w in r.get("workflows") or [] if w.get("status") == "blocked"]),
                    "quiet": r.get("quiet")}
        except Exception:
            return {"ok": False}

    tasks, agents, projects, devices, attention, notifs, ops_sum, dot = await asyncio.gather(
        _v04_tasks_for_dot(), api_agents(), _projects_v2(), _devices_data(), _attention_data(),
        _v04_notifications_for_dot(), _ops_summary(), _dot_data(),
    )
    providers = await _providers_data()
    pv2 = projects.get("projects") if isinstance(projects, dict) else []
    project_summaries = [{
        "id": p.get("id"), "name": p.get("name"), "status": p.get("status"), "stage": p.get("stage"),
        "goal": p.get("goal"), "updated": p.get("updated"),
        "capabilities_count": len(p.get("capabilities") or []),
        "outcomes_count": len(p.get("outcomes") or []),
        "issues_count": len(p.get("issues") or []),
    } for p in pv2]
    dev_summaries = [{
        "id": d.get("id"), "name": d.get("name"), "online": bool(d.get("online")),
        "status": d.get("status"), "summary": d.get("summary"),
    } for d in (devices or {}).get("devices") or []]
    return {
        "server_time": _now_ms(),
        "version": _read_version_info(),
        "agents": (agents or {}).get("agents") or [],
        "providers": providers,
        "dot": dot,
        "tasks": {
            "active": tasks.get("active") or [], "scheduled": tasks.get("scheduled") or [],
            "history": tasks.get("history") or [], "errors": tasks.get("errors") or {},
        },
        "projects_summary": project_summaries,
        "devices_summary": dev_summaries,
        "attention": attention,
        "notifications_unread": notifs.get("unread", 0),
        "ops_summary": ops_sum,
        "fetched_at": _now_ms(),
        "source": "server 同源聚合（不另存状态）",
    }


def _read_dot_status_sync() -> dict[str, Any]:
    """供统一快照使用的轻量 Dot 状态（记忆文件 + 本地会话状态，不额外创建会话）。"""
    try:
        from dot_api import read_memory
        mem = read_memory()
    except Exception:
        mem = {"files": [], "updated_at": None}
    st: dict[str, Any] = {}
    try:
        st = json.loads((STATE / "dot.json").read_text(encoding="utf-8"))
    except Exception:
        st = {}
    return {
        "online": True, "agent": "hermes",
        "session_id": st.get("session_id"), "session_title": st.get("title"),
        "session_created_at": st.get("created_at"), "memory": mem,
    }


@app.get("/api/events/stream", dependencies=[Depends(require_auth)])
async def api_events_stream(request: Request, after: int | None = None, agent: str | None = None, task_id: str | None = None):
    """统一任务事件流：SSE，事件 id 单调递增；支持 Last-Event-ID / after 断线续接与历史回放；不伪造数据。"""
    if after is None:
        hdr = request.headers.get("last-event-id")
        if hdr and hdr.strip().isdigit():
            after = int(hdr.strip())
    if after is None:
        after = await asyncio.to_thread(_max_event_seq_sync)
    q: asyncio.Queue = asyncio.Queue(maxsize=500)
    EVENT_SUBS.add(q)

    async def gen():
        last_sent = after - 1
        try:
            max_seq = await asyncio.to_thread(_max_event_seq_sync)
            rows = await asyncio.to_thread(_query_events_sync, after, max_seq, agent, task_id, 1000)
            for ev in rows:
                last_sent = max(last_sent, ev["seq"])
                yield f"id: {ev['seq']}\ndata: {json.dumps(ev, ensure_ascii=False)}\n\n"
            yield f": replay-done after={last_sent}\n\n"
            while True:
                try:
                    ev = await asyncio.wait_for(q.get(), timeout=15)
                except asyncio.TimeoutError:
                    yield ": ping\n\n"
                    continue
                seq = ev["seq"]
                if seq <= last_sent:
                    continue
                last_sent = seq
                if agent and ev["agent"] != agent:
                    continue
                if task_id and ev["task_id"] != task_id:
                    continue
                yield f"id: {seq}\ndata: {json.dumps(ev, ensure_ascii=False)}\n\n"
        except asyncio.CancelledError:
            raise
        finally:
            EVENT_SUBS.discard(q)

    return StreamingResponse(gen(), media_type="text/event-stream", headers={
        "Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no", "Connection": "keep-alive",
    })


@app.get("/api/events/history", dependencies=[Depends(require_auth)])
async def api_events_history(after: int = 0, limit: int = 200, agent: str | None = None, task_id: str | None = None):
    max_seq = await asyncio.to_thread(_max_event_seq_sync)
    rows = await asyncio.to_thread(_query_events_sync, max(0, after), max_seq, agent, task_id, max(1, min(limit, 1000)))
    return {"events": rows, "max_seq": max_seq, "after": after}


# ---------------------------------------------------------------------------
# 静态 PWA
# ---------------------------------------------------------------------------
app.mount("/releases", StaticFiles(directory=str(RELEASES_DIR)), name="releases")
app.mount("/static", StaticFiles(directory=str(STATIC)), name="static")


@app.get("/")
async def index():
    return FileResponse(STATIC / "index.html", headers={"Cache-Control": "no-cache"})


@app.get("/manifest.webmanifest")
async def manifest():
    return FileResponse(STATIC / "manifest.webmanifest", media_type="application/manifest+json")


@app.get("/sw.js")
async def sw():
    return FileResponse(STATIC / "sw.js", media_type="application/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/favicon.ico")
async def favicon():
    return FileResponse(STATIC / "icons" / "icon-192.png")
