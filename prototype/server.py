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
import os
import re
import secrets
import time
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
        return {"online": False, "error": "电视桥脚本不存在"}
    rc, out, err = await run_cmd(["python3", script, "status"], timeout=3.0)
    last = (out or "").strip().splitlines()[-1] if (out or "").strip() else ""
    try:
        data = json.loads(last) if last else {}
    except Exception:
        data = {}
    if not data.get("ok"):
        return {"online": False, "error": data.get("error") or (err.strip()[:120] if err else "电视无响应")}
    return {"online": True, "result": data.get("result")}


async def _probe_zero() -> dict[str, Any]:
    readme = Path("/opt/data/zero-01/README.md")
    if not readme.exists():
        return {"online": False, "state": "未发现项目目录"}
    text = readme.read_text(encoding="utf-8", errors="ignore")[:4000]
    if "未到手" in text:
        return {"online": False, "state": "设备未到手 · P0 调研与烧卡包已就绪"}
    return {"online": False, "state": "项目存在，未配置在线探针"}


def _cache_fresh(cache: dict[str, Any], ttl: float) -> bool:
    return bool(cache.get("data")) and (time.time() - cache["at"]) < ttl


async def _build_devices(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_device_cache, 40):
        return _device_cache["data"]
    server_task = asyncio.create_task(_probe_server())
    mac_task = asyncio.create_task(_probe_mac())
    mitv_task = asyncio.create_task(_probe_mitv())
    zero_task = asyncio.create_task(_probe_zero())
    server, mac, mitv, zero = await asyncio.gather(server_task, mac_task, mitv_task, zero_task)
    devices = [
        {
            "id": "server", "name": "云服务器", "type": "服务器", "icon": "server",
            "subtitle": "120.53.91.20 · Ubuntu", "online": server.get("online"),
            "summary": (f"{server.get('ncpu','?')} 核 · 负载 {server.get('load',[0])[0]:.2f} · 内存 {server.get('mem_used',0)/1e9:.1f}/{server.get('mem_total',0)/1e9:.1f} GB" if server.get("online") else f"SSH 探测失败：{server.get('error','')}"),
            "detail": server, "last_seen": _now_ms(), "actions": [],
        },
        {
            "id": "mac", "name": "Mac", "type": "电脑", "icon": "laptop",
            "subtitle": "Tailscale / SSH 已配对", "online": mac.get("online"),
            "summary": (f"macOS {mac.get('macos','?')} · {mac.get('model','')}" if mac.get("online") else f"SSH 探测失败：{mac.get('error','')}"),
            "detail": mac, "last_seen": _now_ms(), "actions": [],
        },
        {
            "id": "mitv", "name": "小米电视", "type": "客厅设备", "icon": "tv",
            "subtitle": "MiTV A65 · 云桥接", "online": mitv.get("online"),
            "summary": ("电视在线，可读取音量与播放状态" if mitv.get("online") else f"无响应：{mitv.get('error','')}"),
            "detail": mitv, "last_seen": _now_ms(), "actions": [],
        },
        {
            "id": "zero", "name": "天枢 Zero", "type": "掌上终端", "icon": "chip",
            "subtitle": "M5Stack Cardputer Zero", "online": zero.get("online"),
            "summary": zero.get("state", "状态未知"), "detail": zero, "last_seen": _now_ms(), "actions": [],
        },
    ]
    data = {"devices": devices, "fetched_at": _now_ms()}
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

    return {
        "host": host, "agents": [h_agent, d_agent], "usage": usage,
        "jobs": {"hermes": hermes_jobs, "dsh": dsh_sched,
                 "errors": {"hermes": hj_err, "dsh": dsch_err}},
        "guard": guard_record,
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
            items.append({
                "id": n.get("id"), "agent": "dsh", "kind": n.get("kind") or "info",
                "title": n.get("title") or "DSH 通知", "detail": n.get("detail") or "",
                "time": n.get("time") or 0, "sessionId": n.get("sessionId"),
                "unread": n.get("id") not in read_ids,
            })
    for a in _local_alerts():
        items.append({**a, "unread": a.get("id") not in read_ids})
    items.sort(key=lambda x: x.get("time") or 0, reverse=True)
    unread = sum(1 for i in items if i.get("unread"))
    return {"items": items[:100], "unread": unread, "dsh_error": err}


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


@asynccontextmanager
async def lifespan(app: FastAPI):
    task = asyncio.create_task(_poller())
    try:
        yield
    finally:
        task.cancel()
        await CLIENT.aclose()
        await SSE_CLIENT.aclose()


app = FastAPI(title="天枢 Nexus", docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)


async def _tasks_cached(force: bool = False) -> dict[str, Any]:
    if not force and _cache_fresh(_task_cache, 4):
        return _task_cache["data"]
    data = await _build_tasks()
    _task_cache.update(at=time.time(), data=data)
    return data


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


@app.post("/api/login")
async def login(request: Request):
    if not _origin_ok(request):
        return JSONResponse({"error": "bad_origin"}, status_code=403)
    ip = request.client.host if request.client else "?"
    fails, until = _login_fail.get(ip, (0, 0.0))
    if time.time() < until:
        return JSONResponse({"error": "rate_limited", "detail": "尝试过多，请稍后再试", "retry_after": int(until - time.time()) + 1}, status_code=429)
    try:
        body = await request.json()
    except Exception:
        body = {}
    given = str(body.get("password") or "")
    if not _password_ok(given):
        fails += 1
        if fails >= 5:
            _login_fail[ip] = (0, time.time() + 60)
        else:
            _login_fail[ip] = (fails, 0.0)
        return JSONResponse({"error": "bad_password", "detail": "口令不正确"}, status_code=401)
    _login_fail.pop(ip, None)
    exp = int(time.time()) + COOKIE_AGE
    resp = JSONResponse({"ok": True})
    resp.set_cookie(COOKIE, _sign(exp), max_age=COOKIE_AGE, httponly=True, samesite="strict", path="/")
    return resp


@app.post("/api/logout")
async def logout(request: Request):
    resp = JSONResponse({"ok": True})
    resp.delete_cookie(COOKIE, path="/")
    return resp


@app.get("/api/me")
async def me(request: Request):
    return {"authenticated": _verify(request.cookies.get(COOKIE))}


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
        sid = f"api_nexus_{int(time.time())}_{uuid.uuid4().hex[:6]}"
        data, err = await hermes_post("/api/sessions", {"id": sid, "title": title, "source": "api_server"})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        return {"agent": "hermes", "session": {"id": sid, "title": title, "agent": "hermes", "live": False}}
    if agent == "dsh":
        data, err = await dsh_post("/m/api/sessions", {"cwd": "/opt/data"})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        sid = data.get("sessionId") or data.get("id")
        return {"agent": "dsh", "session": {"id": sid, "title": title, "agent": "dsh", "live": True}}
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


async def _hermes_stream(sid: str, text: str, images: list[dict[str, Any]]) -> AsyncIterator[str]:
    if images:
        content: Any = [{"type": "text", "text": text or "请查看图片"}]
        for im in images:
            content.append({"type": "image_url", "image_url": {"url": f"data:{im.get('mediaType','image/png')};base64,{im.get('data','')}"}})
        message: Any = content
    else:
        message = text
    payload = {"message": message}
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
            yield _sse({"type": "status", "stage": "已连接 Hermes"})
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
                    yield _sse({"type": "status", "stage": "Hermes 正在思考"})
                elif event == "assistant.delta":
                    yield _sse({"type": "delta", "text": data.get("delta") or ""})
                elif event == "assistant.commentary":
                    t = data.get("text")
                    if t:
                        yield _sse({"type": "delta", "text": t})
                elif event in ("tool.started", "tool.completed", "tool.failed"):
                    yield _sse({"type": "tool", "phase": event.split(".")[-1], "name": data.get("tool_name") or "工具"})
                elif event == "tool.progress":
                    yield _sse({"type": "status", "stage": f"工具执行中 · {data.get('tool_name') or ''}".strip(" ·")})
                elif event in ("approval.requested", "question.requested"):
                    yield _sse({"type": "status", "stage": "Hermes 等待你确认（请在 Hermes 客户端处理）"})
                elif event == "assistant.completed":
                    final_text = data.get("content") or final_text
                    yield _sse({"type": "status", "stage": "Hermes 完成回复"})
                elif event == "error":
                    yield _sse({"type": "error", "message": data.get("message") or "Hermes 运行失败"})
                elif event == "done":
                    break
            yield _sse({"type": "done", "text": final_text, "session_id": sid})
    except asyncio.CancelledError:
        raise
    except Exception as exc:  # noqa: BLE001
        yield _sse({"type": "error", "message": f"Hermes 连接中断：{type(exc).__name__}"})
    finally:
        _active_runs.pop(sid, None)


async def _dsh_stream(sid: str, text: str, images: list[dict[str, Any]]) -> AsyncIterator[str]:
    # 基线游标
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
    yield _sse({"type": "status", "stage": "DSH 已接单"})
    if sent.get("mode") == "followup" and sent.get("note") == "agent-idle-followup":
        pass
    seen = base
    final_text = ""
    accumulated = ""
    started = time.time()
    last_ping = time.time()
    completed = False
    yield _sse({"type": "meta", "message_id": sent.get("messageId"), "mode": sent.get("mode")})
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
                    yield _sse({"type": "delta", "text": t})
                    accumulated += t
            elif et == "tool/call":
                name = d.get("name") or d.get("toolName") or "工具"
                yield _sse({"type": "tool", "phase": "started", "name": name})
            elif et == "tool/result":
                name = d.get("name") or d.get("toolName") or "工具"
                yield _sse({"type": "tool", "phase": "completed", "name": name})
            elif et == "turn/start":
                yield _sse({"type": "status", "stage": "DSH 正在执行"})
            elif et == "turn/end":
                completed = True
            elif et == "todo/write":
                yield _sse({"type": "status", "stage": "DSH 更新了任务清单"})
        if completed:
            break
        if time.time() - last_ping > 5:
            yield ": ping\n\n"
            last_ping = time.time()
    if completed:
        yield _sse({"type": "done", "text": final_text or accumulated, "session_id": sid})
    else:
        yield _sse({"type": "error", "message": "等待 DSH 完成超时（任务仍在服务器端继续执行，可稍后回到会话查看）"})


@app.post("/api/agents/{agent}/sessions/{sid}/message", dependencies=[Depends(require_auth)])
async def api_send(agent: str, sid: str, request: Request):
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
        gen = _hermes_stream(sid, text, cleaned)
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
        return {"ok": True}
    if agent == "hermes":
        run_id = _active_runs.get(sid)
        if not run_id:
            return JSONResponse({"error": "not_running", "detail": "当前没有可停止的 Hermes 运行（可能已完成）"}, status_code=409)
        data, err = await hermes_post(f"/v1/runs/{quote(run_id, safe='')}/stop", {})
        if err:
            return JSONResponse({"error": "upstream_error", "detail": err}, status_code=502)
        return {"ok": True}
    return JSONResponse({"error": "unsupported_agent"}, status_code=400)


@app.get("/api/tasks", dependencies=[Depends(require_auth)])
async def api_tasks(force: bool = False):
    return await _tasks_cached(force=force)


@app.get("/api/tasks/{agent}/{tid}", dependencies=[Depends(require_auth)])
async def api_task_detail(agent: str, tid: str, kind: str = "session"):
    if agent == "dsh":
        s_data, s_err = await _dsh_sessions(120)
        session = next((s for s in s_data if s["id"] == tid), None)
        h_data, h_err = await dsh_get("/m/api/history", {"sessionId": tid, "limit": 200})
        jobs, je = await dsh_get("/m/api/jobs", {"sessionId": tid}) if kind == "session" else (None, None)
        todos, te = await dsh_get("/m/api/todos", {"sessionId": tid}) if kind == "session" else (None, None)
        if h_err:
            return JSONResponse({"error": "upstream_error", "detail": h_err}, status_code=502)
        _msgs, acts, timeline = project_dsh_events((h_data or {}).get("events") or [])
        return {
            "agent": "dsh", "id": tid, "title": (session or {}).get("title") or "DSH 任务",
            "session": session, "timeline": timeline, "activities": acts,
            "jobs": (jobs or {}).get("jobs") if isinstance(jobs, dict) else None,
            "todos": (todos or {}).get("todos") if isinstance(todos, dict) else None,
            "fetched_at": _now_ms(),
        }
    if agent == "hermes":
        if kind == "job":
            j_data, j_err = await hermes_get("/api/jobs")
            job = next((j for j in (j_data or {}).get("jobs") or [] if j.get("id") == tid), None)
            if not job:
                return JSONResponse({"error": "not_found", "detail": "未找到该定时任务"}, status_code=404)
            return {"agent": "hermes", "id": tid, "kind": "job", "title": job.get("name"), "job": _hermes_job_view(job),
                    "timeline": [], "activities": [], "fetched_at": _now_ms()}
        m_data, m_err = await hermes_get(f"/api/sessions/{quote(tid, safe='')}/messages", {"limit": 200})
        if m_err:
            return JSONResponse({"error": "upstream_error", "detail": m_err}, status_code=502)
        msgs, acts = project_hermes_messages(m_data.get("data") or [])
        s_list, _ = await _hermes_sessions(100)
        session = next((s for s in s_list if s["id"] == tid), None)
        timeline = []
        for m in msgs:
            timeline.append({"type": "user" if m["role"] == "user" else "assistant",
                             "label": "收到指令" if m["role"] == "user" else "回复",
                             "text": m["text"][:300], "ts": m["ts"]})
        return {"agent": "hermes", "id": tid, "kind": "session", "title": (session or {}).get("title") or "Hermes 任务",
                "session": session, "timeline": timeline[-120:], "activities": acts, "fetched_at": _now_ms()}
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
# 静态 PWA
# ---------------------------------------------------------------------------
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
