"""天枢 Nexus v0.4 · 设备中心 + 太医运维/消息 后端（APIRouter）。

契约：docs/28-v0.4-API契约.md 第 8、10-12 节。

设计要点：
- 所有真实上游只读探测（云服务器 SSH、Mac SSH、太医 SQLite 只读、Zero/MiTV/C152）
  都有短超时 + 10-20 秒缓存；上游失败降级为 online:false + error，绝不抛 500。
- 会改变设备状态的接口必须 confirm:true + 白名单 + 解锁校验（若 server 已启用解锁），
  执行前写审计 `.state/audit.jsonl`（0600）。
- 模块内所有路径相对本文件解析（Path(__file__).resolve().parent），不依赖 cwd。
- 导出 build_router(auth_dependency=None, emit_event=None, notifications_provider=None)。
"""
from __future__ import annotations

import asyncio
import base64
import inspect
import json
import logging
import mimetypes
import os
import re
import shlex
import sqlite3
import sys
import tempfile
import time
from pathlib import Path
from typing import Any, Callable
from urllib.parse import quote

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse
from starlette.background import BackgroundTask

LOG = logging.getLogger("nexus.device_ops")

# ---------------------------------------------------------------------------
# 路径与常量（全部相对模块自身解析）
# ---------------------------------------------------------------------------
BASE_DIR = Path(__file__).resolve().parent
STATE_DIR = BASE_DIR / ".state"
AUDIT_FILE = STATE_DIR / "audit.jsonl"
ACTIONS_FILE = STATE_DIR / "device_actions.json"

TAIYI_DB = Path("/opt/data/pv-extra/taiyi/db/taiyi.db")
TAIYI_SOURCE = "太医 AIOps /opt/data/pv-extra/taiyi/db/taiyi.db（只读）"
ZERO_README = Path("/opt/data/tianshu-116/README.md")
MITV_SCRIPT = "/opt/data/mitvcinema/tv_cloud.py"

SSH_KEY = "/opt/data/.ssh/id_vault"
SSH_SERVER_TARGET = "root@120.53.91.20"
SSH_MAC_TARGET = "mac"

CACHE_TTL = 15.0          # 契约要求缓存 10-20s
SSH_TIMEOUT = 6.5         # 短超时
LOG_TIMEOUT = 8.0
MAC_SSH_TIMEOUT = 20.0
FILE_SSH_TIMEOUT = 9.0

DEFAULT_SERVER_ACTIONS = ["taiyi-web"]
MAC_ACTIONS_ALLOWED = ["bridge_restart"]
ACTION_VERBS = {
    "container_restart": "restart",
    "container_start": "start",
    "container_stop": "stop",
}
CONTAINER_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$")
INCIDENT_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{1,127}$")
SECRET_TOKEN_RE = re.compile(r"(?i)(token|password|passwd|secret|api[_-]?key)[=:]\s*\S+")

MAC_ROOTS = [
    "~/Projects",
    "~/Documents/deepseek-harness-default-workspace",
    "~/WorkBuddy",
]
MAC_DENY_NAMES = {
    ".ssh", ".dsh", ".codex", ".aws", ".gnupg", ".config", ".kube",
    ".netrc", ".npmrc", ".pypirc", ".env", "id_rsa", "id_ed25519",
    "known_hosts", "authorized_keys",
}
MANUAL_INCIDENT_TYPES = {
    "manual_maintenance", "monitoring_false_positive", "manual",
    "needs_user", "needs_human",
}
AUTO_OPERATOR_STATUSES = {"auto", "automatic", "ok", "handled", "resolved", "none"}

SERVER_SOURCE = "SSH root@120.53.91.20（docker/systemctl/crontab/proc/df/curl）只读"
MAC_SOURCE = "SSH mac（xuanbo@MacBook-Pro：sysctl/vm_stat/df/netstat/launchctl/ps）只读"
SERVER_API_URLS = {
    "http://127.0.0.1:8788/": "taiyi-web",
    "https://127.0.0.1:18443/health": "mitv-api",
    "http://127.0.0.1:9119/v1/health": "hermes-api",
    "http://172.17.0.2:3080/": "dsh-web",
}

_cache: dict[str, tuple[float, Any]] = {}
_net_sample: dict[str, Any] = {}
_mac_net_sample: dict[str, Any] = {}


def clear_caches() -> None:
    """测试/手动刷新用：清空所有读缓存与速率采样。"""
    _cache.clear()
    _net_sample.clear()
    _mac_net_sample.clear()


# ---------------------------------------------------------------------------
# 基础工具
# ---------------------------------------------------------------------------
def _now_ms() -> int:
    return int(time.time() * 1000)


def _to_int(value: Any) -> int | None:
    try:
        if value is None or value == "":
            return None
        return int(float(value))
    except Exception:
        return None


def _to_float(value: Any) -> float | None:
    try:
        if value is None or value == "":
            return None
        return float(value)
    except Exception:
        return None


def _to_ms(value: Any) -> int:
    x = _to_float(value)
    if not x or x <= 0:
        return 0
    return int(x * 1000) if x < 1e12 else int(x)


def _redact(text: str, limit: int = 300) -> str:
    return SECRET_TOKEN_RE.sub(lambda m: m.group(0).split("=")[0].split(":")[0] + "=***", str(text or ""))[:limit]


async def run_cmd(argv: list[str], timeout: float = SSH_TIMEOUT) -> tuple[int, str, str]:
    """执行本地命令（可被单测 mock）。不通过 shell，无注入面。"""
    try:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            stdin=asyncio.subprocess.DEVNULL,
        )
    except Exception as exc:  # noqa: BLE001
        return 1, "", f"{type(exc).__name__}: {exc}"
    try:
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


async def ssh_server(cmd: str, timeout: float = SSH_TIMEOUT) -> tuple[int, str, str]:
    return await run_cmd(
        [
            "ssh", "-i", SSH_KEY, "-o", "BatchMode=yes",
            "-o", f"ConnectTimeout={max(1, int(timeout))}",
            "-o", "StrictHostKeyChecking=accept-new",
            SSH_SERVER_TARGET, cmd,
        ],
        timeout,
    )


async def ssh_mac(cmd: str, timeout: float = MAC_SSH_TIMEOUT) -> tuple[int, str, str]:
    return await run_cmd(
        [
            "ssh", "-o", "BatchMode=yes",
            "-o", f"ConnectTimeout={max(1, int(timeout))}",
            SSH_MAC_TARGET, cmd,
        ],
        timeout,
    )


async def _cached(key: str, loader: Callable[[], Any], ttl: float = CACHE_TTL) -> Any:
    now = time.time()
    ent = _cache.get(key)
    if ent is not None and (now - ent[0]) < ttl:
        return ent[1]
    data = await loader()
    _cache[key] = (time.time(), data)
    return data


def _sections(out: str, names: list[str]) -> dict[str, str]:
    """按 __NAME__ 标记切分 SSH 输出。"""
    wanted = set(names)
    res: dict[str, list[str]] = {n: [] for n in names}
    cur: str | None = None
    for line in (out or "").splitlines():
        s = line.strip()
        if s.startswith("__") and s.endswith("__") and len(s) > 4:
            name = s.strip("_")
            if name in wanted:
                cur = name
                continue
            if cur is not None:
                cur = None
                continue
        if cur is not None:
            res[cur].append(line)
    return {k: "\n".join(v).strip("\n") for k, v in res.items()}


def _first_line(text: str) -> str:
    for ln in (text or "").splitlines():
        if ln.strip():
            return ln.strip()
    return ""


# ---------------------------------------------------------------------------
# 审计 / 白名单 / 解锁
# ---------------------------------------------------------------------------
def _audit_action(action: str, target: str, result: str) -> None:
    """追加写审计，始终尝试收紧到 0600。失败静默（不阻断接口）。"""
    try:
        STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
        rec = {
            "ts": _now_ms(),
            "actor": "nexus",
            "action": str(action),
            "target": str(target),
            "result": _redact(result, 200),
        }
        with open(AUDIT_FILE, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
        try:
            os.chmod(AUDIT_FILE, 0o600)
        except Exception:
            pass
    except Exception as exc:  # noqa: BLE001
        LOG.warning("audit write failed: %s", type(exc).__name__)


def _norm_name_list(raw: Any) -> list[str]:
    out: list[str] = []
    if isinstance(raw, list):
        for x in raw:
            if isinstance(x, str) and x.strip():
                out.append(x.strip())
            elif isinstance(x, dict):
                nm = x.get("name") or x.get("target") or x.get("id")
                if isinstance(nm, str) and nm.strip():
                    out.append(nm.strip())
    elif isinstance(raw, dict):
        for k, v in raw.items():
            if isinstance(k, str) and k.strip() and v:
                out.append(k.strip())
    elif isinstance(raw, str) and raw.strip():
        out = [raw.strip()]
    # 去重保持顺序
    seen: set[str] = set()
    res = []
    for x in out:
        if x not in seen:
            seen.add(x)
            res.append(x)
    return res


def _load_actions_config() -> dict[str, list[str]]:
    cfg = {"server": list(DEFAULT_SERVER_ACTIONS), "mac": list(MAC_ACTIONS_ALLOWED)}
    try:
        if ACTIONS_FILE.exists():
            raw = json.loads(ACTIONS_FILE.read_text(encoding="utf-8"))
            if isinstance(raw, list):
                names = _norm_name_list(raw)
                if names:
                    cfg["server"] = names
            elif isinstance(raw, dict):
                allowed = raw.get("allowed") if isinstance(raw.get("allowed"), dict) else raw
                srv = allowed.get("server", allowed.get("containers", allowed.get("server_actions")))
                if srv is not None:
                    names = _norm_name_list(srv)
                    if names:
                        cfg["server"] = names
                mac = allowed.get("mac")
                if mac is not None:
                    names = _norm_name_list(mac)
                    # Mac 仅实现 bridge_restart
                    cfg["mac"] = [x for x in names if x in MAC_ACTIONS_ALLOWED]
    except Exception as exc:  # noqa: BLE001
        LOG.warning("device_actions.json 读取失败，使用默认白名单: %s", type(exc).__name__)
    return cfg


def _server_actions_allowed() -> list[str]:
    return list(_load_actions_config()["server"])


def _mac_actions_allowed() -> list[str]:
    return list(_load_actions_config()["mac"])


def _elevation_guard(request: Request):
    """若 server 模块已加载并启用了解锁状态，复用其 _require_elevated 校验。

    返回 None 表示无需解锁或已解锁；否则返回 server 的 403 JSONResponse。
    """
    for modname in ("server", "__main__"):
        mod = sys.modules.get(modname)
        fn = getattr(mod, "_require_elevated", None) if mod is not None else None
        if callable(fn):
            try:
                guard = fn(request)
            except Exception:  # noqa: BLE001
                guard = None
            if guard is not None:
                return guard
            return None
    return None


async def _read_json_body(request: Request) -> dict[str, Any]:
    try:
        body = await request.json()
    except Exception:
        return {}
    return body if isinstance(body, dict) else {}


def _need_confirm_response(status_code: int = 200):
    return JSONResponse({"ok": False, "need_confirm": True}, status_code=status_code)


# ---------------------------------------------------------------------------
# 云服务器面板
# ---------------------------------------------------------------------------
_SERVER_PROBE_CMD = r"""
echo __HOST__; hostname 2>/dev/null
echo __OS__; (. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")
echo __KERNEL__; uname -r 2>/dev/null
echo __UPTIME__; cut -d' ' -f1 /proc/uptime 2>/dev/null
echo __CORES__; nproc 2>/dev/null
echo __LOAD__; cat /proc/loadavg 2>/dev/null
echo __STAT1__; head -1 /proc/stat 2>/dev/null
sleep 0.35
echo __STAT2__; head -1 /proc/stat 2>/dev/null
echo __MEM__; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null
echo __DF__; df -B1 / 2>/dev/null
echo __STORAGE__; df -B1 -x tmpfs -x devtmpfs -x overlay -x squashfs -x fuse.cosfs 2>/dev/null
echo __NET__; cat /proc/net/dev 2>/dev/null
echo __DOCKERPS__; docker ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}|{{.State}}|{{.Ports}}' 2>/dev/null
echo __IMAGES__; docker images --format '{{.Repository}}|{{.Tag}}|{{.Size}}|{{.ID}}' 2>/dev/null
echo __SERVICES__; systemctl list-units --type=service --all --no-pager --no-legend --plain 2>/dev/null
echo __CRON_ROOT__; crontab -l 2>/dev/null
echo __CRON_HERMES__; crontab -u hermes -l 2>/dev/null
echo __PS__; ps -eo pid=,comm=,args= 2>/dev/null | grep -E 'taiyi/bin/taiyi|dsh web|uvicorn server:app|hermes|p4x|bridge' | grep -v grep | head -25
echo __CERT__; cat /var/lib/nexus-cert/status.json 2>/dev/null; echo
echo __BACKUPS__; for d in /opt/hermes-agent/data/backups /opt/data/backups /opt/nexus-backups /var/backups; do if [ -d "$d" ]; then echo "BDIR|$d"; find "$d" -maxdepth 1 -mindepth 1 -printf 'BITEM|%T@|%s|%p\n' 2>/dev/null | sort -t'|' -k2,2nr | head -8; else echo "BNODIR|$d"; fi; done
echo __HTTP__; for u in http://127.0.0.1:8788/ https://127.0.0.1:18443/health http://127.0.0.1:9119/v1/health http://172.17.0.2:3080/; do printf '%s ' "$u"; curl -sk -m 3 -o /dev/null -w '%{http_code} %{time_total}' "$u" 2>/dev/null; echo; done
echo __END__
"""

_SERVER_SECTIONS = [
    "HOST", "OS", "KERNEL", "UPTIME", "CORES", "LOAD", "STAT1", "STAT2", "MEM",
    "DF", "STORAGE", "NET", "DOCKERPS", "IMAGES", "SERVICES", "CRON_ROOT",
    "CRON_HERMES", "PS", "CERT", "BACKUPS", "HTTP",
]


def _server_panel_skeleton() -> dict[str, Any]:
    return {
        "online": False,
        "hostname": None,
        "os": None,
        "kernel": None,
        "uptime_sec": None,
        "metrics": {
            "cpu": {"cores": None, "usage_pct": None, "load": None},
            "memory": {"total": None, "used": None, "available": None},
            "disk": {"total": None, "used": None, "available": None, "pct": None},
            "network": {
                "rx_bytes": None, "tx_bytes": None,
                "rx_rate": None, "tx_rate": None, "interfaces": [],
            },
        },
        "containers": [],
        "images": [],
        "services": [],
        "cron": [],
        "agents": [],
        "api_health": [],
        "storage": [],
        "backups": [],
        "actions_allowed": _server_actions_allowed(),
        "fetched_at": _now_ms(),
        "source": SERVER_SOURCE,
    }


def _parse_cpu_usage(line1: str, line2: str) -> float | None:
    def parse(line: str):
        parts = line.split()
        if len(parts) < 5 or parts[0] != "cpu":
            return None
        try:
            vals = [int(x) for x in parts[1:9]]
        except ValueError:
            return None
        idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
        return sum(vals), idle

    a, b = parse(line1), parse(line2)
    if not a or not b:
        return None
    dt = b[0] - a[0]
    di = b[1] - a[1]
    if dt <= 0:
        return None
    pct = (dt - di) * 100.0 / dt
    return round(max(0.0, min(100.0, pct)), 1)


def _parse_server_panel(out: str) -> dict[str, Any]:
    panel = _server_panel_skeleton()
    raw = _sections(out, _SERVER_SECTIONS)
    panel["online"] = True
    panel["hostname"] = _first_line(raw["HOST"]) or None
    panel["os"] = _first_line(raw["OS"]) or None
    panel["kernel"] = _first_line(raw["KERNEL"]) or None
    panel["uptime_sec"] = _to_int(_first_line(raw["UPTIME"]))
    cores = _to_int(_first_line(raw["CORES"]))
    load_parts = (raw["LOAD"].split() or [])[:3]
    load: list[float] = []
    for x in load_parts:
        try:
            load.append(float(x))
        except ValueError:
            pass
    usage = _parse_cpu_usage(_first_line(raw["STAT1"]), _first_line(raw["STAT2"]))
    panel["metrics"]["cpu"] = {
        "cores": cores,
        "usage_pct": usage,
        "load": load if len(load) == 3 else None,
    }

    # 内存
    mem_kb: dict[str, int] = {}
    for line in raw["MEM"].splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            n = _to_int(v.strip().split()[0] if v.strip() else None)
            if n is not None:
                mem_kb[k.strip()] = n
    if "MemTotal" in mem_kb:
        total = mem_kb["MemTotal"] * 1024
        available = (mem_kb.get("MemAvailable") or mem_kb.get("MemFree") or 0) * 1024
        panel["metrics"]["memory"] = {
            "total": total,
            "used": max(0, total - available),
            "available": available,
        }

    # 根磁盘
    df_lines = [ln for ln in raw["DF"].splitlines() if ln.strip()]
    if len(df_lines) >= 2:
        parts = df_lines[1].split()
        if len(parts) >= 5:
            try:
                d_total, d_used, d_avail = int(parts[1]), int(parts[2]), int(parts[3])
                panel["metrics"]["disk"] = {
                    "total": d_total, "used": d_used, "available": d_avail,
                    "pct": _to_int(parts[4].rstrip("%")),
                }
            except ValueError:
                pass

    # 存储挂载点
    storage: list[dict[str, Any]] = []
    seen_mounts: set[str] = set()
    for line in raw["STORAGE"].splitlines():
        parts = line.split()
        if len(parts) < 6 or not parts[4].endswith("%"):
            continue
        mount = " ".join(parts[5:])
        if mount in seen_mounts or mount.startswith("/var/lib/docker"):
            continue
        try:
            total, used, avail = int(parts[1]), int(parts[2]), int(parts[3])
        except ValueError:
            continue
        seen_mounts.add(mount)
        storage.append({
            "mount": mount, "total": total, "used": used, "available": avail,
            "pct": _to_int(parts[4].rstrip("%")),
        })
        if len(storage) >= 10:
            break
    panel["storage"] = storage

    # 网络
    rx_total = tx_total = 0
    interfaces: list[dict[str, Any]] = []
    for line in raw["NET"].splitlines():
        if ":" not in line:
            continue
        iface, data = line.split(":", 1)
        iface = iface.strip()
        if not iface or iface == "lo":
            continue
        parts = data.split()
        if len(parts) < 10:
            continue
        try:
            rx, tx = int(parts[0]), int(parts[8])
        except ValueError:
            continue
        rx_total += rx
        tx_total += tx
        interfaces.append({"name": iface, "rx_bytes": rx, "tx_bytes": tx})
    net: dict[str, Any] = {
        "rx_bytes": rx_total, "tx_bytes": tx_total,
        "rx_rate": None, "tx_rate": None, "interfaces": interfaces,
    }
    now = time.time()
    prev = _net_sample.get("v")
    if prev and now - prev.get("at", 0) > 0.5:
        dt = now - prev["at"]
        net["rx_rate"] = int(max(0, rx_total - prev.get("rx", rx_total)) / dt)
        net["tx_rate"] = int(max(0, tx_total - prev.get("tx", tx_total)) / dt)
    if rx_total or tx_total:
        _net_sample.update(at=now, v={"at": now, "rx": rx_total, "tx": tx_total})
    panel["metrics"]["network"] = net

    # 容器
    containers: list[dict[str, Any]] = []
    for line in raw["DOCKERPS"].splitlines():
        if not line.strip():
            continue
        parts = line.split("|", 4)
        if len(parts) < 5:
            continue
        containers.append({
            "name": parts[0].strip(), "image": parts[1].strip(),
            "status": parts[2].strip(), "state": parts[3].strip(),
            "ports": parts[4].strip(),
        })
    panel["containers"] = containers

    # 镜像
    images: list[dict[str, Any]] = []
    for line in raw["IMAGES"].splitlines():
        if not line.strip():
            continue
        parts = line.split("|", 3)
        if len(parts) < 4:
            continue
        images.append({
            "repo": parts[0].strip(), "tag": parts[1].strip(),
            "size": parts[2].strip(), "id": parts[3].strip(),
        })
    panel["images"] = images

    # 服务
    svc_re = re.compile(
        r"(nginx|docker|c152|mitv|taiyi|hermes|nexus|dsh|tailscale|ssh|cron|cert|"
        r"p4x|fail2ban|brain|beat|^cap\.service|jarvis|life-archive|athena|cutflow|"
        r"mihomo|rclone)", re.I
    )
    services: list[dict[str, Any]] = []
    fallback: list[dict[str, Any]] = []
    for line in raw["SERVICES"].splitlines():
        parts = line.split(None, 4)
        if len(parts) < 4:
            continue
        item = {"name": parts[0], "state": parts[2], "sub": parts[3]}
        fallback.append(item)
        if svc_re.search(parts[0]):
            services.append(item)
        if len(services) >= 30:
            break
    panel["services"] = services or fallback[:20]

    # cron
    cron: list[dict[str, Any]] = []
    for user, key in (("root", "CRON_ROOT"), ("hermes", "CRON_HERMES")):
        for line in raw[key].splitlines():
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            if s.startswith("@"):
                bits = s.split(None, 1)
                schedule = bits[0]
                command = bits[1] if len(bits) > 1 else ""
            else:
                bits = s.split(None, 5)
                if len(bits) < 6:
                    continue
                schedule = " ".join(bits[:5])
                command = bits[5]
            cron.append({"user": user, "schedule": schedule, "command": _redact(command, 300)})
            if len(cron) >= 40:
                break
    panel["cron"] = cron

    # 智能体/关键进程
    ps_rows: list[tuple[str, str]] = []
    for line in raw["PS"].splitlines():
        parts = line.split(None, 2)
        if len(parts) >= 3:
            ps_rows.append((parts[0], parts[2]))
    def pid_for(needle: str) -> str | None:
        for pid, args in ps_rows:
            if needle in args and "grep" not in args:
                return pid
        return None
    taiyi_pid = pid_for("taiyi/bin/taiyi executor")
    dsh_pid = pid_for("dsh web")
    hermes_container = next((c for c in containers if c["name"] == "hermes-gateway"), None)
    hermes_pid = pid_for("gateway run") or pid_for("hermes-agent")
    hermes_running = bool(hermes_container and hermes_container["state"] == "running") or bool(hermes_pid)
    agents: list[dict[str, Any]] = []
    for name, running, pid in (
        ("hermes", hermes_running, hermes_pid),
        ("dsh", bool(dsh_pid), dsh_pid),
        ("taiyi", bool(taiyi_pid), taiyi_pid),
    ):
        item: dict[str, Any] = {"name": name, "status": "running" if running else "stopped"}
        if pid:
            item["pid"] = _to_int(pid)
        agents.append(item)
    panel["agents"] = agents

    # 上游接口健康（从宿主机本地 curl 探测）
    api_health: list[dict[str, Any]] = []
    for line in raw["HTTP"].splitlines():
        s = line.strip()
        if not s:
            continue
        parts = s.split()
        if len(parts) < 2:
            continue
        url = parts[0]
        code = _to_int(parts[1]) or 0
        t = _to_float(parts[2]) if len(parts) > 2 else None
        ok = code != 0 and ((200 <= code < 400) or code in (401, 403))
        api_health.append({
            "name": SERVER_API_URLS.get(url, url),
            "url": url,
            "ok": ok,
            "status": code,
            "latency_ms": int(round(t * 1000)) if t is not None else None,
        })
    panel["api_health"] = api_health

    # 备份
    backups: list[dict[str, Any]] = []
    bdirs: list[str] = []
    bnodirs: list[str] = []
    for line in raw["BACKUPS"].splitlines():
        s = line.strip()
        if s.startswith("BDIR|"):
            bdirs.append(s.split("|", 1)[1])
        elif s.startswith("BNODIR|"):
            bnodirs.append(s.split("|", 1)[1])
        elif s.startswith("BITEM|"):
            parts = s.split("|", 3)
            if len(parts) < 4:
                continue
            mtime = _to_float(parts[1]) or 0
            size = _to_int(parts[2]) or 0
            backups.append({"path": parts[3], "size": size, "mtime": int(mtime)})
    backups.sort(key=lambda x: x.get("mtime") or 0, reverse=True)
    panel["backups"] = backups[:15]
    if not panel["backups"]:
        panel["backups_note"] = (
            "未发现可用备份条目（已探测 "
            + "、".join(bnodirs or ["/opt/hermes-agent/data/backups", "/opt/data/backups", "/opt/nexus-backups", "/var/backups"])
            + "）"
        )

    # 证书状态摘要（/var/lib/nexus-cert/status.json）
    cert_text = raw["CERT"].strip()
    if cert_text:
        try:
            cert = json.loads(cert_text)
            panel["certificates"] = {
                "ok": bool(cert.get("ok")),
                "checked_at": cert.get("checked_at"),
                "count": len(cert.get("certs") or []),
                "errors": cert.get("errors") or "",
            }
        except Exception:
            panel["certificates"] = {"ok": False, "error": "status.json 解析失败"}

    panel["fetched_at"] = _now_ms()
    return panel


async def server_panel(force: bool = False) -> dict[str, Any]:
    if force:
        _cache.pop("server_panel", None)

    async def load() -> dict[str, Any]:
        panel = _server_panel_skeleton()
        try:
            rc, out, err = await ssh_server(_SERVER_PROBE_CMD, timeout=SSH_TIMEOUT + 1.5)
        except Exception as exc:  # noqa: BLE001
            panel["error"] = f"{type(exc).__name__}: {str(exc)[:120]}"
            panel["fetched_at"] = _now_ms()
            return panel
        if rc != 0 or not out.strip():
            panel["error"] = _redact((err or out or "ssh failed").strip(), 160) or "ssh failed"
            panel["fetched_at"] = _now_ms()
            return panel
        try:
            parsed = _parse_server_panel(out)
            parsed["actions_allowed"] = _server_actions_allowed()
            return parsed
        except Exception as exc:  # noqa: BLE001
            panel["error"] = f"无法解析主机指标：{type(exc).__name__}"
            panel["fetched_at"] = _now_ms()
            return panel

    return await _cached("server_panel", load)


# ---------------------------------------------------------------------------
# 容器日志 / 白名单动作
# ---------------------------------------------------------------------------
async def container_logs(name: str, tail: int = 100) -> dict[str, Any]:
    if not CONTAINER_RE.match(name or ""):
        return {"name": name, "logs": "", "error": "invalid_container_name"}
    n = max(1, min(_to_int(tail) or 100, 2000))
    cmd = f"docker logs --tail {n} {shlex.quote(name)} 2>&1"
    try:
        rc, out, err = await ssh_server(cmd, timeout=LOG_TIMEOUT)
    except Exception as exc:  # noqa: BLE001
        return {"name": name, "logs": "", "error": f"{type(exc).__name__}: {str(exc)[:120]}"}
    logs = out or ""
    # 截断防止超大响应
    if len(logs) > 200_000:
        logs = logs[:200_000] + "\n…（已截断）"
    result: dict[str, Any] = {"name": name, "logs": logs}
    if rc != 0:
        result["error"] = _redact((err or "docker logs failed").strip(), 200)
    return result


async def server_action(action: str, target: str, confirm: Any, note: str = "") -> tuple[dict[str, Any], int]:
    if action not in ACTION_VERBS:
        return {"ok": False, "error": "unknown_action", "detail": "仅支持 container_restart|container_start|container_stop"}, 400
    if not CONTAINER_RE.match(target or ""):
        return {"ok": False, "error": "invalid_target", "detail": "容器名非法"}, 400
    if confirm is not True:
        return {"ok": False, "need_confirm": True}, 200
    allowed = _server_actions_allowed()
    if target not in allowed:
        _audit_action(action, target, "rejected:not_in_whitelist")
        return {"ok": False, "error": "target_not_allowed", "detail": f"容器 {target} 不在白名单 {allowed}"}, 403
    verb = ACTION_VERBS[action]
    cmd = f"docker {verb} {shlex.quote(target)}"
    try:
        rc, out, err = await ssh_server(cmd, timeout=20.0)
    except Exception as exc:  # noqa: BLE001
        _audit_action(action, target, f"failed:{type(exc).__name__}")
        return {"ok": False, "error": "action_failed", "detail": f"{type(exc).__name__}: {str(exc)[:120]}"}, 502
    if rc != 0:
        detail = _redact((err or out or "docker action failed").strip(), 200)
        _audit_action(action, target, f"failed:rc={rc}:{detail}")
        return {"ok": False, "error": "action_failed", "detail": detail, "exit_code": rc}, 502
    output = (out or "").strip()[:500]
    _audit_action(action, target, f"ok{(': ' + note[:120]) if note else ''}")
    return {"ok": True, "result": {"action": action, "target": target, "output": output, "exit_code": 0}}, 200


# ---------------------------------------------------------------------------
# Mac 面板
# ---------------------------------------------------------------------------
_MAC_PANEL_PY = r"""
import concurrent.futures as cf, os, plistlib, subprocess

HOME = os.path.expanduser("~")
DSH_BIN = "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"
APP_PLIST = "/Applications/DeepSeek Harness.app/Contents/Info.plist"

def run(argv, timeout=3.0):
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as exc:
        return 124, "", "timeout"
    except Exception as exc:
        return 1, "", type(exc).__name__

def sh(cmd, timeout=3.5):
    return run(["/bin/sh", "-c", cmd], timeout=timeout)

def combined(argv, timeout=3.5):
    rc, out, err = run(argv, timeout=timeout)
    return rc, (out or "") + (err or ""), ""

def dsh_version():
    rc, out, err = run([DSH_BIN, "--version"], timeout=2.0)
    if rc == 0 and out.strip():
        return 0, out, ""
    try:
        with open(APP_PLIST, "rb") as fh:
            ver = plistlib.load(fh).get("CFBundleShortVersionString") or ""
        return (0 if ver else 1), (ver + "\n") if ver else "", "fallback-info-plist"
    except Exception as exc:
        return 1, "", type(exc).__name__

tasks = {
    "HOST": lambda: run(["hostname"], 2.0),
    "OS": lambda: run(["sw_vers", "-productVersion"], 2.0),
    "MODEL": lambda: run(["sysctl", "-n", "hw.model"], 2.0),
    "BOOT": lambda: run(["sysctl", "-n", "kern.boottime"], 2.0),
    "CORES": lambda: run(["sysctl", "-n", "hw.ncpu"], 2.0),
    "LOAD": lambda: run(["sysctl", "-n", "vm.loadavg"], 2.0),
    "MEMSIZE": lambda: run(["sysctl", "-n", "hw.memsize"], 2.0),
    "VMSTAT": lambda: run(["vm_stat"], 2.0),
    "DF": lambda: run(["df", "-k", "/"], 2.0),
    "NET": lambda: run(["netstat", "-ib"], 2.5),
    "DSHCLI": dsh_version,
    "DSHRUN": lambda: sh('ps -axo pid=,command= 2>/dev/null | grep -F "DeepSeek Harness" | grep -v grep | head -5 | awk \'{print $1}\''),
    "BRIDGEHEALTH": lambda: run(["curl", "-s", "-m", "3", "http://127.0.0.1:8787/health"], 3.5),
    "BRIDGEPLIST": lambda: sh('ls -1 "$HOME/Library/LaunchAgents/com.dsh.bridge.plist" 2>/dev/null'),
    "LAUNCH": lambda: sh('launchctl list 2>/dev/null | grep -Ei "com\\.dsh|com\\.taiyi|com\\.hermes|com\\.mitvcinema|nexus" | head -20'),
    "CODEXV": lambda: run([os.path.join(HOME, ".local/bin/codex"), "--version"], 3.5),
    "CODEXAUTH": lambda: combined([os.path.join(HOME, ".local/bin/codex"), "login", "status"], 3.5),
    "PS": lambda: sh('ps -axo pid=,pcpu=,pmem=,comm= -r 2>/dev/null | head -14'),
    "ROOTS": lambda: (0, "\n".join(
        ("YES|" if os.path.isdir(os.path.join(HOME, r)) else "NO|") + os.path.join(HOME, r)
        for r in ("Projects", "Documents/deepseek-harness-default-workspace", "WorkBuddy")
    ) + "\n", ""),
}
proj_dir = os.path.join(HOME, "Projects")
try:
    proj_dirs = [os.path.join(proj_dir, n) for n in sorted(os.listdir(proj_dir)) if os.path.isdir(os.path.join(proj_dir, n))]
except Exception:
    proj_dirs = []

def proj_info(d):
    rc, br, _ = run(["git", "-C", d, "rev-parse", "--abbrev-ref", "HEAD"], 1.5)
    rc2, cm, _ = run(["git", "-C", d, "log", "-1", "--format=%h %s"], 1.5)
    return d + "|" + (br.strip() if rc == 0 else "") + "|" + (cm.strip() if rc2 == 0 else "")

with cf.ThreadPoolExecutor(max_workers=12) as ex:
    futs = {k: ex.submit(fn) for k, fn in tasks.items()}
    pfuts = [ex.submit(proj_info, d) for d in proj_dirs]
    results = {k: f.result() for k, f in futs.items()}
    proj_lines = [f.result() for f in pfuts]

results["PROJECTS"] = (0, "\n".join(proj_lines) + ("\n" if proj_lines else ""), "")
for name in ("HOST", "OS", "MODEL", "BOOT", "CORES", "LOAD", "MEMSIZE", "VMSTAT", "DF", "NET",
             "DSHCLI", "DSHRUN", "BRIDGEHEALTH", "BRIDGEPLIST", "LAUNCH", "CODEXV", "CODEXAUTH",
             "PS", "ROOTS", "PROJECTS"):
    rc, out, err = results[name]
    print("__%s__" % name)
    if out:
        print(out.rstrip("\n"))
print("__END__")
"""
_MAC_PANEL_CMD = "python3 -c " + shlex.quote(_MAC_PANEL_PY)

_MAC_SECTIONS = [
    "HOST", "OS", "MODEL", "BOOT", "CORES", "LOAD", "MEMSIZE", "VMSTAT", "DF",
    "NET", "DSHCLI", "DSHRUN", "BRIDGEHEALTH", "BRIDGEPLIST", "LAUNCH",
    "CODEXV", "CODEXAUTH", "PS", "ROOTS", "PROJECTS",
]
_PS_SKIP = {"ps", "head", "sort", "awk", "sed", "curl", "ssh", "netstat", "sh", "zsh", "bash", "grep", "tail"}


def _mac_panel_skeleton() -> dict[str, Any]:
    return {
        "online": False,
        "hostname": None,
        "os": None,
        "model": None,
        "uptime_sec": None,
        "metrics": {
            "cpu_load": None,
            "memory": {"total": None, "used": None, "available": None},
            "disk": {"total": None, "used": None, "available": None, "pct": None},
            "network": {"rx_bytes": None, "tx_bytes": None, "interfaces": []},
        },
        "projects": [],
        "dsh": {"running": False, "version": None, "bridge_ok": False},
        "codex": {"version": None, "auth": None},
        "processes": [],
        "services": [],
        "files_roots": [],
        "capabilities": [],
        "actions_allowed": _mac_actions_allowed(),
        "fetched_at": _now_ms(),
        "source": MAC_SOURCE,
    }


def _parse_mac_vmstat(text: str) -> tuple[int, dict[str, int]]:
    page_size = 4096
    m = re.search(r"page size of (\d+) bytes", text)
    if m:
        page_size = int(m.group(1))
    pages: dict[str, int] = {}
    for line in text.splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        mm = re.search(r"\d+", v)
        if mm:
            pages[k.strip()] = int(mm.group(0))
    return page_size, pages


def _parse_mac_netstat(text: str) -> dict[str, Any]:
    rows: list[dict[str, Any]] = []
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 11:
            continue
        if not parts[2].startswith("<Link#"):
            continue
        if parts[0] == "lo0":
            continue
        try:
            rx = int(parts[6])
            tx = int(parts[9])
        except ValueError:
            continue
        rows.append({"name": parts[0], "rx_bytes": rx, "tx_bytes": tx})
    if not rows:
        return {"rx_bytes": None, "tx_bytes": None, "interfaces": []}
    preferred = next((r for r in rows if r["name"] == "en0"), rows[0])
    total_rx = sum(r["rx_bytes"] for r in rows)
    total_tx = sum(r["tx_bytes"] for r in rows)
    net: dict[str, Any] = {
        "rx_bytes": preferred["rx_bytes"],
        "tx_bytes": preferred["tx_bytes"],
        "rx_rate": None,
        "tx_rate": None,
        "interfaces": rows,
    }
    now = time.time()
    prev = _mac_net_sample.get("v")
    if prev and now - prev.get("at", 0) > 0.5:
        dt = now - prev["at"]
        net["rx_rate"] = int(max(0, total_rx - prev.get("rx", total_rx)) / dt)
        net["tx_rate"] = int(max(0, total_tx - prev.get("tx", total_tx)) / dt)
    if total_rx or total_tx:
        _mac_net_sample.update(at=now, v={"at": now, "rx": total_rx, "tx": total_tx})
    return net


def _parse_mac_panel(out: str) -> dict[str, Any]:
    panel = _mac_panel_skeleton()
    raw = _sections(out, _MAC_SECTIONS)
    panel["online"] = True
    panel["hostname"] = _first_line(raw["HOST"]) or None
    os_ver = _first_line(raw["OS"])
    panel["os"] = f"macOS {os_ver}" if os_ver else None
    panel["model"] = _first_line(raw["MODEL"]) or None

    # uptime via kern.boottime
    boot_m = re.search(r"sec\s*=\s*(\d+)", raw["BOOT"])
    if boot_m:
        panel["uptime_sec"] = max(0, int(time.time() - int(boot_m.group(1))))

    # CPU 负载
    load_m = re.search(r"\{([^}]*)\}", raw["LOAD"])
    if load_m:
        try:
            vals = [float(x) for x in load_m.group(1).split()[:3]]
            panel["metrics"]["cpu_load"] = vals if len(vals) == 3 else None
        except ValueError:
            pass
    cores = _to_int(_first_line(raw["CORES"]))
    if cores is not None:
        panel["metrics"]["cores"] = cores

    # 内存
    total = _to_int(_first_line(raw["MEMSIZE"]))
    if total:
        page_size, pages = _parse_mac_vmstat(raw["VMSTAT"])
        avail_pages = pages.get("Pages free", 0) + pages.get("Pages inactive", 0) + pages.get("Pages speculative", 0)
        available = avail_pages * page_size
        panel["metrics"]["memory"] = {
            "total": total,
            "used": max(0, total - available),
            "available": available,
        }

    # 磁盘
    df_lines = [ln for ln in raw["DF"].splitlines() if ln.strip()]
    if len(df_lines) >= 2:
        parts = df_lines[1].split()
        if len(parts) >= 6:
            try:
                total_k, used_k, avail_k = int(parts[1]), int(parts[2]), int(parts[3])
                panel["metrics"]["disk"] = {
                    "total": total_k * 1024,
                    "used": used_k * 1024,
                    "available": avail_k * 1024,
                    "pct": _to_int(parts[4].rstrip("%")),
                }
            except ValueError:
                pass

    # 网络
    panel["metrics"]["network"] = _parse_mac_netstat(raw["NET"])

    # DSH
    version = _first_line(raw["DSHCLI"]) or None
    run_pids = []
    for ln in raw["DSHRUN"].splitlines():
        first = ln.strip().split()[0] if ln.strip() else ""
        if first.isdigit():
            run_pids.append(first)
    bridge_ok = False
    health_line = _first_line(raw["BRIDGEHEALTH"])
    bridge_detail = health_line or "无响应"
    if health_line.startswith("{"):
        try:
            hd = json.loads(health_line)
            bridge_ok = bool(hd.get("ok"))
            bridge_detail = json.dumps(hd, ensure_ascii=False)
        except Exception:
            bridge_ok = False
    panel["dsh"] = {
        "running": bool(run_pids),
        "version": version,
        "bridge_ok": bridge_ok,
        "bridge_detail": bridge_detail,
    }
    panel["dsh"]["bridge_plist"] = bool(_first_line(raw["BRIDGEPLIST"]))

    # Codex
    codex_version = _first_line(raw["CODEXV"]) or None
    auth_raw = _first_line(raw["CODEXAUTH"])
    auth_lower = auth_raw.lower()
    if "logged in using" in auth_lower:
        m = re.search(r"logged in using (.+)", auth_raw, re.I)
        auth = f"logged_in:{m.group(1).strip()}" if m else "logged_in"
    elif "not logged in" in auth_lower:
        auth = "not_logged_in"
    elif "logged in" in auth_lower:
        auth = "logged_in"
    elif auth_raw:
        auth = auth_raw[:80]
    else:
        auth = None
    panel["codex"] = {"version": codex_version, "auth": auth}

    # 进程
    procs: list[dict[str, Any]] = []
    for line in raw["PS"].splitlines():
        parts = line.strip().split(None, 3)
        if len(parts) < 4:
            continue
        pid_s, cpu_s, mem_s, comm = parts
        name = os.path.basename(comm.strip()) or comm.strip()
        if name.lower() in _PS_SKIP or name.startswith("("):
            continue
        pid = _to_int(pid_s)
        cpu = _to_float(cpu_s)
        mem = _to_float(mem_s)
        if pid is None:
            continue
        procs.append({"name": name, "pid": pid, "cpu": cpu, "mem": mem})
        if len(procs) >= 10:
            break
    panel["processes"] = procs

    # launchctl 服务
    services: list[dict[str, Any]] = []
    for line in raw["LAUNCH"].splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) < 3:
            continue
        pid_s, status_s, label = parts
        if pid_s.isdigit() and int(pid_s) > 0:
            status = f"running (pid {pid_s})"
        else:
            status = f"loaded (exit={status_s})"
        services.append({"label": label.strip(), "status": status})
    panel["services"] = services

    # 文件根
    roots_existing: list[str] = []
    roots_missing: list[str] = []
    for line in raw["ROOTS"].splitlines():
        if "|" not in line:
            continue
        flag, path = line.split("|", 1)
        path = path.strip()
        if flag.strip() == "YES":
            roots_existing.append(path)
        else:
            roots_missing.append(path)
    panel["files_roots"] = roots_existing

    # 项目
    projects: list[dict[str, Any]] = []
    for line in raw["PROJECTS"].splitlines():
        if "|" not in line:
            continue
        parts = line.split("|", 2)
        path = parts[0].strip()
        if not path:
            continue
        projects.append({
            "name": os.path.basename(path.rstrip("/")) or path,
            "path": path,
            "branch": (parts[1].strip() if len(parts) > 1 and parts[1].strip() else None),
            "last_commit": (parts[2].strip() if len(parts) > 2 and parts[2].strip() else None),
        })
    panel["projects"] = projects

    # 能力清单
    caps: list[dict[str, Any]] = []
    caps.append({
        "name": "system_metrics", "available": True,
        "detail": "sysctl/vm_stat/df/netstat 真实采集",
    })
    caps.append({
        "name": "projects", "available": True,
        "detail": f"~/Projects 下发现 {len(projects)} 个目录",
    })
    caps.append({
        "name": "files", "available": bool(roots_existing),
        "detail": "白名单根：" + ("、".join(roots_existing) if roots_existing else "无"),
        **({"reason": "白名单根目录均不存在"} if not roots_existing else {}),
    })
    for missing in roots_missing:
        short = missing.replace("/Users/", "~/").split("/")[-1] or missing
        if "deepseek-harness-default-workspace" in missing:
            caps.append({
                "name": "files:deepseek-harness-workspace", "available": False,
                "detail": f"{short} 不在 Mac 上",
                "reason": "目录不存在，仅其余白名单根可浏览",
            })
    caps.append({
        "name": "file_upload", "available": True,
        "detail": "写入 ~/Downloads/nexus-inbox/（文件名校验、0600）",
    })
    caps.append({
        "name": "dsh", "available": bool(run_pids),
        "detail": f"桌面进程 {len(run_pids)} 个 · CLI {version or '未获取'}",
        **({"reason": "未发现 DeepSeek Harness 进程"} if not run_pids else {}),
    })
    caps.append({
        "name": "dsh_bridge", "available": bridge_ok,
        "detail": f"127.0.0.1:8787/health → {bridge_detail[:120]}",
        **({"reason": "桥接健康检查失败或未运行"} if not bridge_ok else {}),
    })
    caps.append({
        "name": "codex", "available": bool(codex_version),
        "detail": f"{codex_version or '未安装'} · {auth or '未登录'}",
        **({"reason": "~/.local/bin/codex 不可用"} if not codex_version else {}),
    })
    caps.append({
        "name": "launch_services", "available": True,
        "detail": f"launchctl 相关服务 {len(services)} 项",
    })
    caps.append({
        "name": "bridge_restart", "available": bool(panel["dsh"].get("bridge_plist")),
        "detail": "仅 bridge_restart：需 confirm:true + 白名单，执行前备份 bridge.py",
        **({"reason": "未发现 com.dsh.bridge.plist"} if not panel["dsh"].get("bridge_plist") else {}),
    })
    panel["capabilities"] = caps
    panel["fetched_at"] = _now_ms()
    return panel


async def mac_panel(force: bool = False) -> dict[str, Any]:
    if force:
        _cache.pop("mac_panel", None)

    async def load() -> dict[str, Any]:
        panel = _mac_panel_skeleton()
        try:
            rc, out, err = await ssh_mac(_MAC_PANEL_CMD, timeout=MAC_SSH_TIMEOUT + 1.5)
        except Exception as exc:  # noqa: BLE001
            panel["error"] = f"{type(exc).__name__}: {str(exc)[:120]}"
            panel["fetched_at"] = _now_ms()
            return panel
        if rc != 0 or not out.strip():
            panel["error"] = _redact((err or out or "ssh failed").strip(), 160) or "ssh failed"
            panel["fetched_at"] = _now_ms()
            return panel
        try:
            parsed = _parse_mac_panel(out)
            parsed["actions_allowed"] = _mac_actions_allowed()
            return parsed
        except Exception as exc:  # noqa: BLE001
            panel["error"] = f"无法解析 Mac 指标：{type(exc).__name__}"
            panel["fetched_at"] = _now_ms()
            return panel

    return await _cached("mac_panel", load)


# ---------------------------------------------------------------------------
# Mac 文件浏览 / 上传 / 下载（远端 Python 校验 + realpath 防逃逸）
# ---------------------------------------------------------------------------
_MAC_FILE_HELPER = r'''
import base64, json, mimetypes, os, stat, sys

def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False))
    sys.exit(0)

def fail(code, detail=""):
    emit({"ok": False, "error": code, "detail": detail})

HOME = os.path.realpath(os.path.expanduser("~"))
ROOTS = [os.path.realpath(os.path.expanduser(p)) for p in ("~/Projects", "~/Documents/deepseek-harness-default-workspace", "~/WorkBuddy", "~/Downloads/nexus-inbox")]
DENY_NAMES = {".ssh", ".dsh", ".codex", ".aws", ".gnupg", ".config", ".kube", ".netrc", ".npmrc", ".pypirc", ".env", "id_rsa", "id_ed25519", "known_hosts", "authorized_keys"}

def check_path(p, allow_root=False):
    if not isinstance(p, str) or not p.strip() or "\x00" in p:
        fail("bad_path", "路径为空或非法")
    raw = p.strip()
    if raw == "~":
        raw = HOME
    elif raw.startswith("~/"):
        raw = HOME + raw[1:]
    if not os.path.isabs(raw):
        fail("bad_path", "路径必须是绝对路径或 ~/ 开头")
    parts = raw.split("/")
    for part in parts:
        if part in DENY_NAMES:
            fail("sensitive_not_allowed", "禁止访问敏感目录或文件")
        if part == "..":
            fail("bad_path", "禁止包含 ..")
        if part.startswith(".") and part not in ("", "."):
            fail("hidden_not_allowed", "禁止访问隐藏文件或目录")
    rp = os.path.realpath(raw)
    for part in rp.split("/"):
        if part in DENY_NAMES:
            fail("sensitive_not_allowed", "禁止访问敏感目录或文件")
        if part.startswith(".") and part not in ("", "."):
            fail("hidden_not_allowed", "禁止访问隐藏文件或目录")
    root = None
    for r in ROOTS:
        if allow_root and rp == r:
            root = r; break
        if rp.startswith(r + os.sep):
            root = r; break
    if root is None:
        fail("outside_roots", "路径不在允许的根目录内")
    return raw, rp, root

def main():
    try:
        req = json.loads(base64.b64decode(sys.argv[1]).decode("utf-8"))
    except Exception:
        fail("bad_request", "payload 非法")
    op = req.get("op")
    if op == "list":
        p = req.get("path") or ""
        if not p:
            existing = [r for r in ROOTS if os.path.isdir(r)]
            if not existing:
                fail("roots_missing", "白名单根目录均不存在")
            rp = existing[0]
            root = rp
        else:
            _raw, rp, root = check_path(p, allow_root=True)
        if not os.path.exists(rp):
            fail("not_found", "路径不存在")
        if not os.path.isdir(rp):
            fail("not_a_directory", "不是目录")
        parent = None
        if rp != root:
            cand = os.path.dirname(rp)
            if cand == root or cand.startswith(root + os.sep):
                parent = cand
        dirs = []
        files = []
        try:
            entries = list(os.scandir(rp))
        except Exception as exc:
            fail("read_failed", str(exc)[:120])
        for e in entries:
            nm = e.name
            if nm.startswith(".") or nm in DENY_NAMES:
                continue
            try:
                if e.is_symlink():
                    continue
                st = e.stat(follow_symlinks=False)
            except Exception:
                continue
            full = os.path.join(rp, nm)
            if stat.S_ISDIR(st.st_mode):
                dirs.append({"name": nm, "path": full})
            elif stat.S_ISREG(st.st_mode):
                mime = mimetypes.guess_type(nm)[0] or "application/octet-stream"
                files.append({"name": nm, "path": full, "size": int(st.st_size), "mtime_ms": int(st.st_mtime * 1000), "mime": mime})
        dirs.sort(key=lambda x: x["name"].lower())
        files.sort(key=lambda x: x["name"].lower())
        emit({"ok": True, "path": rp, "parent": parent, "dirs": dirs, "files": files})
    elif op == "read":
        _raw, rp, _root = check_path(req.get("path"))
        if not os.path.exists(rp):
            fail("not_found", "文件不存在")
        if os.path.isdir(rp):
            fail("not_a_file", "目标是目录")
        if not os.path.isfile(rp):
            fail("not_a_file", "不是普通文件")
        try:
            st = os.stat(rp)
            if st.st_size > 1000000:
                fail("binary_or_too_large", "文件超过 1MB")
            data = open(rp, "rb").read()
        except SystemExit:
            raise
        except Exception as exc:
            fail("read_failed", str(exc)[:120])
        if b"\x00" in data[:8192]:
            fail("binary_or_too_large", "二进制文件")
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            fail("binary_or_too_large", "非 UTF-8 文本")
        truncated = len(text) > 256000
        if truncated:
            text = text[:256000]
        mime = mimetypes.guess_type(rp)[0] or "text/plain"
        emit({"ok": True, "path": rp, "name": os.path.basename(rp), "size": int(st.st_size), "mime": mime, "content": text, "encoding": "utf-8", "truncated": truncated})
    elif op == "download":
        _raw, rp, _root = check_path(req.get("path"))
        if not os.path.exists(rp):
            fail("not_found", "文件不存在")
        if os.path.isdir(rp):
            fail("not_a_file", "目标是目录")
        if not os.path.isfile(rp):
            fail("not_a_file", "不是普通文件")
        try:
            st = os.stat(rp)
            if st.st_size > 20 * 1024 * 1024:
                fail("too_large", "文件超过 20MB")
            data = open(rp, "rb").read()
        except SystemExit:
            raise
        except Exception as exc:
            fail("read_failed", str(exc)[:120])
        emit({"ok": True, "path": rp, "name": os.path.basename(rp), "size": len(data), "mime": mimetypes.guess_type(rp)[0] or "application/octet-stream", "content_base64": base64.b64encode(data).decode()})
    elif op == "upload":
        name = req.get("name")
        if not isinstance(name, str) or not name or len(name) > 200:
            fail("invalid_name", "文件名非法")
        if any(ch in name for ch in ("/", "\\", "\x00")) or name in (".", "..") or name.startswith("."):
            fail("invalid_name", "文件名非法")
        if any(ord(ch) < 32 for ch in name):
            fail("invalid_name", "文件名含控制字符")
        if name in DENY_NAMES or name.split(".")[0] in DENY_NAMES:
            fail("sensitive_not_allowed", "禁止写入敏感文件名")
        try:
            data = base64.b64decode(req.get("content_base64") or "", validate=True)
        except Exception:
            fail("invalid_base64", "content_base64 非法")
        if len(data) > 20 * 1024 * 1024:
            fail("too_large", "文件超过 20MB")
        inbox = os.path.join(HOME, "Downloads", "nexus-inbox")
        os.makedirs(inbox, mode=0o700, exist_ok=True)
        inbox_real = os.path.realpath(inbox)
        if os.path.dirname(inbox_real) != os.path.realpath(os.path.join(HOME, "Downloads")):
            fail("outside_roots", "inbox 路径异常")
        target = os.path.join(inbox_real, name)
        if os.path.dirname(target) != inbox_real:
            fail("invalid_name", "文件名非法")
        tmp = target + ".part-" + str(os.getpid())
        try:
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "wb") as fh:
                fh.write(data)
            os.replace(tmp, target)
            os.chmod(target, 0o600)
        except Exception as exc:
            try:
                os.unlink(tmp)
            except Exception:
                pass
            fail("write_failed", str(exc)[:120])
        emit({"ok": True, "path": target, "size": len(data)})
    else:
        fail("unknown_op", "未知操作")

main()
'''


async def _run_mac_file_op(op: str, payload: dict[str, Any], timeout: float = FILE_SSH_TIMEOUT) -> dict[str, Any]:
    data = {"op": op, **payload}
    b64 = base64.b64encode(json.dumps(data, ensure_ascii=False).encode("utf-8")).decode("ascii")
    cmd = "python3 -c " + shlex.quote(_MAC_FILE_HELPER) + " " + shlex.quote(b64)
    try:
        rc, out, err = await ssh_mac(cmd, timeout=timeout)
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": "ssh_failed", "detail": f"{type(exc).__name__}: {str(exc)[:100]}"}
    if rc != 0:
        return {"ok": False, "error": "ssh_failed", "detail": _redact((err or out or "ssh failed").strip(), 160)}
    last = ""
    for line in (out or "").splitlines():
        if line.strip().startswith("{"):
            last = line.strip()
    if not last:
        return {"ok": False, "error": "bad_response", "detail": "Mac 文件助手无有效响应"}
    try:
        res = json.loads(last)
    except Exception:
        return {"ok": False, "error": "bad_response", "detail": "Mac 文件助手响应解析失败"}
    return res if isinstance(res, dict) else {"ok": False, "error": "bad_response"}


def _mac_file_error(res: dict[str, Any]):
    err = str(res.get("error") or "mac_file_error")
    detail = str(res.get("detail") or "")
    if err in ("not_found", "roots_missing"):
        code = 404
    elif err in ("hidden_not_allowed", "sensitive_not_allowed", "outside_roots"):
        code = 403
    elif err in ("bad_path", "invalid_name", "invalid_base64", "not_a_directory", "not_a_file", "too_large", "unknown_op", "bad_request"):
        code = 400
    elif err == "binary_or_too_large":
        code = 400
    elif err in ("ssh_failed", "bad_response"):
        return JSONResponse({"error": "mac_unreachable", "detail": detail}, status_code=503)
    else:
        code = 502
    body: dict[str, Any] = {"error": err, "detail": detail}
    if err == "binary_or_too_large":
        body = {"error": "binary_or_too_large"}
    return JSONResponse(body, status_code=code)


def _safe_unlink(path: str) -> None:
    try:
        os.unlink(path)
    except Exception:
        pass


# ---------------------------------------------------------------------------
# 其他设备面板：Zero / MiTV / C152 / P4X
# ---------------------------------------------------------------------------
def _zero_peer_and_beat(out_ts: str, out_beat: str) -> tuple[dict[str, Any] | None, float | None]:
    peer = None
    if out_ts:
        try:
            d = json.loads(out_ts)
            for p in (d.get("Peer") or {}).values():
                names = " ".join([str(p.get("HostName") or ""), str(p.get("DNSName") or "")]).lower()
                if "cardputer-zero" in names or "cardputer" in names:
                    peer = p
                    break
        except Exception:
            peer = None
    beat = None
    try:
        if out_beat:
            beat = float(out_beat.strip().splitlines()[-1])
    except Exception:
        beat = None
    return peer, beat


def _zero_readme_version() -> str:
    if not ZERO_README.exists():
        return ""
    try:
        first = ZERO_README.read_text(encoding="utf-8", errors="ignore").splitlines()[0]
        m = re.search(r"天枢\s*([0-9][\w.]+)", first)
        return m.group(1) if m else ""
    except Exception:
        return ""


async def _zero_device_panel() -> dict[str, Any]:
    version = _zero_readme_version()
    ts_task = ssh_server("tailscale status --json", timeout=7.0)
    beat_task = ssh_server(
        "python3 -c \"import sqlite3; c=sqlite3.connect('file:/opt/hermes-agent/data/state.db?mode=ro', uri=True); "
        "r=c.execute('select max(last_heartbeat) from gateway_heartbeats').fetchone(); print(r[0] if r else '')\"",
        timeout=7.0,
    )
    results = await asyncio.gather(ts_task, beat_task, return_exceptions=True)
    ts_res = results[0] if isinstance(results[0], tuple) else (255, "", str(results[0]))
    beat_res = results[1] if isinstance(results[1], tuple) else (255, "", str(results[1]))
    rc, out, err = ts_res
    brc, bout, berr = beat_res
    peer, beat = _zero_peer_and_beat(out if rc == 0 else "", bout if brc == 0 else "")
    now = time.time()
    beat_age = int(now - beat) if beat else None
    peer_online = bool(peer and peer.get("Online"))
    online = peer_online and beat_age is not None and beat_age < 3600
    if online:
        state = "online"
        summary = f"在线 · 天枢 {version or '0.4.x'} · 心跳 {beat_age} 秒前"
        detail_text = "Tailscale 与云桥心跳均正常"
    elif peer_online and beat_age is not None and beat_age >= 3600:
        state = "fault"
        summary = f"Tailscale 在线，但云桥心跳已过期 {beat_age // 60} 分钟（{version or '天枢'}）"
        detail_text = "云桥心跳过期"
    elif beat_age is not None and beat_age < 3600:
        state = "fault"
        summary = f"云桥心跳正常（{beat_age} 秒前），Tailscale 未在线"
        detail_text = "Tailscale 未发现在线节点"
    else:
        state = "offline"
        reasons = []
        if rc != 0:
            reasons.append("tailscale 探测失败：" + _redact(err or out or "ssh failed", 80))
        if brc != 0:
            reasons.append("心跳探测失败：" + _redact(berr or bout or "ssh failed", 80))
        summary = "离线：未发现 Tailscale 在线节点，云桥心跳不可用"
        detail_text = "；".join(reasons) or "无在线证据"

    ts_detail = (
        f"节点 {peer.get('HostName') or '-'} · {peer.get('TailscaleIPs') or '-'} · online={peer_online}"
        if peer else "未发现 cardputer-zero 节点"
    )
    beat_detail = f"最近心跳 {beat_age} 秒前" if beat_age is not None else "无心跳记录"
    caps = [
        {
            "name": "tailscale", "available": peer_online, "detail": ts_detail,
            **({"reason": "未发现 cardputer-zero Tailscale 节点在线"} if not peer_online else {}),
        },
        {
            "name": "cloud_bridge_heartbeat",
            "available": bool(beat_age is not None and beat_age < 3600),
            "detail": beat_detail,
            **({"reason": "心跳缺失或超过 1 小时"} if not (beat_age is not None and beat_age < 3600) else {}),
        },
        {
            "name": "voice_call", "available": False,
            "detail": "README 描述 F7 通话（固件 0.4.8）",
            "reason": "设备端功能需真机实测，无远程验证接口",
        },
        {
            "name": "task_dispatch", "available": False,
            "detail": "README 描述 F8 派发（需设备八位 PIN）",
            "reason": "设备端功能需真机实测，无远程验证接口",
        },
        {
            "name": "task_panel", "available": False,
            "detail": "README 描述 F9 任务列表",
            "reason": "设备端功能需真机实测，无远程验证接口",
        },
    ]
    return {
        "id": "zero", "name": "Cardputer Zero", "type": "掌上终端",
        "online": online, "status": state, "summary": summary,
        "detail": {
            "readme_version": version or None,
            "tailscale": {"online": peer_online, "host": (peer or {}).get("HostName"),
                          "ip": (peer or {}).get("TailscaleIPs")} if peer else None,
            "heartbeat": beat, "heartbeat_age_sec": beat_age,
            "note": detail_text,
        },
        "capabilities": caps,
        "source": "Tailscale peers + /opt/hermes-agent/data/state.db gateway_heartbeats + /opt/data/tianshu-116",
        "fetched_at": _now_ms(),
    }


async def _mitv_device_panel() -> dict[str, Any]:
    online = None
    error = ""
    result: Any = None
    if not Path(MITV_SCRIPT).exists():
        error = f"MiTV 云桥脚本不存在：{MITV_SCRIPT}"
    else:
        try:
            rc, out, err = await run_cmd(["python3", MITV_SCRIPT, "status"], timeout=8.0)
        except Exception as exc:  # noqa: BLE001
            rc, out, err = 1, "", f"{type(exc).__name__}: {exc}"
        last = out.strip().splitlines()[-1] if out.strip() else ""
        data: dict[str, Any] = {}
        if last:
            try:
                data = json.loads(last)
            except Exception:
                data = {}
        if rc == 0 and data.get("ok"):
            result = data.get("result")
            if isinstance(result, dict) and isinstance(result.get("online"),bool):
                online = result["online"]
            elif isinstance(result, dict) and isinstance(result.get("volume"), (int,float)):
                online = True
        else:
            if rc == 124:
                error = "tv_cloud.py status 超时，无法判断电视状态"
            elif data.get("error"):
                error = str(data.get("error"))
            else:
                error = _redact((err or out or "MiTV 无响应").strip(), 160)
    reason_offline = None if online else (error or ("电视报告离线" if online is False else "云桥可达，电视状态未知"))
    caps = []
    for cap_name, desc in (
        ("status", "读取音量与播放状态"),
        ("volume", "音量 get/up/down"),
        ("playback", "播放状态/播放控制"),
        ("open_mitvhub", "打开 MiTVHub"),
        ("open_app", "打开指定应用/搜索"),
    ):
        cap: dict[str, Any] = {"name": cap_name, "available": online is True, "detail": desc}
        if not online:
            cap["reason"] = reason_offline
        caps.append(cap)
    return {
        "id": "mitv", "name": "小米电视 MiTV A65", "type": "客厅设备",
        "online": online, "status": "online" if online else ("offline" if online is False else "unknown"),
        "summary": "电视在线，可读取音量与播放状态" if online else reason_offline,
        "detail": {"result": result} if online else {"error": error},
        "capabilities": caps,
        "source": "MiTV 云桥 /opt/data/mitvcinema/tv_cloud.py status（离线降级）",
        "fetched_at": _now_ms(),
    }


async def _c152_device_panel() -> dict[str, Any]:
    cmd = (
        "systemctl is-active c152-bridge 2>/dev/null; echo ---; "
        "curl -sk -m 4 -o /dev/null -w '%{http_code}' https://172.17.0.1/healthz 2>/dev/null"
    )
    try:
        rc, out, err = await ssh_server(cmd, timeout=7.0)
    except Exception as exc:  # noqa: BLE001
        rc, out, err = 1, "", f"{type(exc).__name__}: {exc}"
    lines = [x.strip() for x in (out or "").splitlines() if x.strip()]
    service = lines[0] if lines else "unknown"
    health = lines[-1] if lines else ""
    active = service == "active"
    online = active and health == "200"
    state = "online" if online else ("fault" if active else "offline")
    if online:
        summary = "C152 对讲机桥接服务在线（设备端连接未单独验证）"
    elif active:
        summary = f"C152 桥接服务 active，但内部健康检查 HTTP {health or '000'}"
    else:
        summary = "C152 桥接服务未运行"
    err_text = None if rc == 0 else _redact((err or out or "ssh failed").strip(), 120)
    caps = [
        {
            "name": "bridge_service", "available": active,
            "detail": f"systemd c152-bridge={service}",
            **({"reason": "c152-bridge 未处于 active"} if not active else {}),
        },
        {
            "name": "internal_health", "available": health == "200",
            "detail": f"HTTPS 172.17.0.1/healthz → HTTP {health or '000'}",
            **({"reason": f"健康检查返回 {health or '000'}"} if health != "200" else {}),
        },
        {
            "name": "device_link", "available": False,
            "detail": "设备端连接未单独验证",
            "reason": "无设备侧回执接口，仅能确认宿主机桥接服务与内部健康",
        },
        {
            "name": "voice_relay", "available": online,
            "detail": "C152 语音桥接转发" if online else "桥接未就绪",
            **({"reason": summary} if not online else {}),
        },
        {
            "name": "codex_gateway", "available": False,
            "detail": "宿主 c152-codex-gateway 服务存在，本面板未单独探测",
            "reason": "未纳入本次只读探测命令",
        },
    ]
    detail: dict[str, Any] = {
        "service": service, "internal_health_http": health,
        "rc": rc,
    }
    if err_text:
        detail["error"] = err_text
    return {
        "id": "c152", "name": "C152 对讲机", "type": "随身设备",
        "online": online, "status": state, "summary": summary,
        "detail": detail, "capabilities": caps,
        "source": "systemd c152-bridge + 宿主机 HTTPS 172.17.0.1/healthz",
        "fetched_at": _now_ms(),
    }


def _p4x_device_panel() -> dict[str, Any]:
    caps = [
        {
            "name": "device", "available": False,
            "detail": "未发现 CoreP4X 歌词屏硬件/服务注册",
            "reason": "设备未部署或未接入",
        },
        {
            "name": "now_playing", "available": False,
            "detail": "workspace 文档记录 Mac 临时 venv pyatv 0.14.0 可免配对读取 HomePod 进度（~/.atv_samples.jsonl 为历史采样，已停）",
            "reason": "无常驻读取服务，不能实时光纤状态",
        },
        {
            "name": "lyrics_display", "available": False,
            "detail": "未发现歌词渲染端或显示接口",
            "reason": "显示端未部署",
        },
        {
            "name": "playback_control", "available": False,
            "detail": "文档未验证 HomePod 控制能力",
            "reason": "无可用控制接口",
        },
    ]
    return {
        "id": "p4x", "name": "CoreP4X 歌词屏", "type": "歌词屏",
        "online": False, "status": "unavailable",
        "summary": "未部署：无 CoreP4X 设备/服务，仅有 HomePod 直连可行性记录",
        "detail": {
            "doc": "/opt/data/workspace/06_Operations/环境踩坑与设备直连.md",
            "note": "文档仅验证 Mac pyatv 可读取 HomePod 播放进度；未发现 P4X 服务/API/硬件注册，故不伪造在线",
        },
        "capabilities": caps,
        "source": "workspace 设备直连文档 + 未发现本机/网络 CoreP4X 服务",
        "fetched_at": _now_ms(),
    }


async def device_panel(device_id: str, force: bool = False) -> dict[str, Any]:
    if force:
        _cache.pop(f"device:{device_id}", None)

    async def load() -> dict[str, Any]:
        if device_id == "zero":
            try:
                return await _zero_device_panel()
            except Exception as exc:  # noqa: BLE001
                return {"id": "zero", "name": "Cardputer Zero", "type": "掌上终端", "online": False,
                        "status": "offline", "summary": f"探测失败：{type(exc).__name__}",
                        "detail": {"error": str(exc)[:120]}, "capabilities": [],
                        "source": "Tailscale + gateway_heartbeats", "fetched_at": _now_ms()}
        if device_id == "mitv":
            try:
                return await _mitv_device_panel()
            except Exception as exc:  # noqa: BLE001
                return {"id": "mitv", "name": "小米电视 MiTV A65", "type": "客厅设备", "online": False,
                        "status": "offline", "summary": f"探测失败：{type(exc).__name__}",
                        "detail": {"error": str(exc)[:120]}, "capabilities": [],
                        "source": "MiTV 云桥", "fetched_at": _now_ms()}
        if device_id == "c152":
            try:
                return await _c152_device_panel()
            except Exception as exc:  # noqa: BLE001
                return {"id": "c152", "name": "C152 对讲机", "type": "随身设备", "online": False,
                        "status": "offline", "summary": f"探测失败：{type(exc).__name__}",
                        "detail": {"error": str(exc)[:120]}, "capabilities": [],
                        "source": "systemd c152-bridge", "fetched_at": _now_ms()}
        if device_id == "p4x":
            return _p4x_device_panel()
        return {"error": "device_not_found"}

    return await _cached(f"device:{device_id}", load)


# ---------------------------------------------------------------------------
# 太医 incidents
# ---------------------------------------------------------------------------
def _read_taiyi_sync() -> dict[str, Any]:
    db_path = Path(TAIYI_DB)
    if not db_path.exists():
        return {"ok": False, "error": f"太医数据库不可读（{db_path} 不存在）"}
    try:
        con = sqlite3.connect(f"file:{db_path}?mode=ro&immutable=1", uri=True, timeout=2)
        con.row_factory = sqlite3.Row
        try:
            inc_rows = [dict(r) for r in con.execute(
                "select * from incidents order by case when status='resolved' then 1 else 0 end, last_seen desc limit 100"
            ).fetchall()]
            act_rows = [dict(r) for r in con.execute(
                "select incident_id, ts, action_id, status, detail from actions order by ts desc"
            ).fetchall()]
            wf_rows = [dict(r) for r in con.execute(
                "select name, status, blocked_reason, next_action, updated_at from workflows order by updated_at desc"
            ).fetchall()]
        finally:
            con.close()
        return {"ok": True, "incidents": inc_rows, "actions": act_rows, "workflows": wf_rows}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": f"太医数据读取失败：{type(exc).__name__}: {str(exc)[:120]}"}


def _incident_related(inc: dict[str, Any]) -> dict[str, Any]:
    related: dict[str, Any] = {}
    fp = str(inc.get("fingerprint") or "")
    m = re.search(r"device:([^:]+)", fp)
    if m:
        related["device"] = m.group(1)
    return related


def _incident_need_user(inc: dict[str, Any], actions: list[dict[str, Any]]) -> tuple[bool, str]:
    status = str(inc.get("status") or "")
    if status == "resolved":
        return False, "事故已解决"
    reasons: list[str] = []
    op = inc.get("operator_status")
    if op not in (None, "") and str(op).strip().lower() not in AUTO_OPERATOR_STATUSES:
        reasons.append(f"operator_status={op} 需人工确认")
    itype = str(inc.get("incident_type") or "")
    if itype in MANUAL_INCIDENT_TYPES:
        reasons.append(f"事故类型 {itype} 需人工处理")
    attempts = _to_int(inc.get("attempts")) or 0
    max_attempts = _to_int(inc.get("max_attempts"))
    auto_evidence = bool(inc.get("action_id")) or bool(actions) or attempts > 0
    if not auto_evidence:
        reasons.append("无自动修复动作")
    elif max_attempts is not None and attempts >= max_attempts:
        reasons.append(f"自动修复次数已达上限（{attempts}/{max_attempts}）")
    if reasons:
        return True, "；".join(reasons)
    cap = str(max_attempts) if max_attempts is not None else "∞"
    return False, f"自动处理中（{attempts}/{cap}）"


def _map_incident(inc: dict[str, Any], actions_map: dict[str, list[dict[str, Any]]]) -> dict[str, Any]:
    iid = inc.get("id")
    raw_actions = actions_map.get(str(iid), [])
    actions = [
        {
            "ts": a.get("ts"),
            "action_id": a.get("action_id"),
            "status": a.get("status"),
            "detail": a.get("detail") or "",
        }
        for a in raw_actions
    ]
    need_user, reason = _incident_need_user(inc, raw_actions)
    resolved = str(inc.get("status") or "") == "resolved"
    return {
        "id": iid,
        "title": inc.get("title") or "",
        "severity": inc.get("severity") or "info",
        "status": inc.get("status") or "unknown",
        "what_happened": inc.get("title") or "",
        "impact": inc.get("root_cause") or "",
        "resolved": resolved,
        "resolved_at": inc.get("resolved_at"),
        "resolution": inc.get("resolution"),
        "actions": actions,
        "need_user": need_user,
        "need_user_reason": reason,
        "how_to_handle": inc.get("runbook") or "未提供处理手册，请查看太医事故详情与证据",
        "target": {"type": "incident", "id": iid},
        "related": _incident_related(inc),
        "timestamps": {
            "first_seen": inc.get("first_seen"),
            "last_seen": inc.get("last_seen"),
            "updated_at": inc.get("updated_at"),
        },
        "source": "taiyi",
    }


def _map_workflow(wf: dict[str, Any]) -> dict[str, Any]:
    return {
        "name": wf.get("name"),
        "status": wf.get("status") or "unknown",
        "blocked_reason": wf.get("blocked_reason"),
        "next_action": wf.get("next_action"),
        "updated_at": wf.get("updated_at"),
    }


async def ops_incidents(force: bool = False) -> dict[str, Any]:
    if force:
        _cache.pop("ops_incidents", None)

    async def load() -> dict[str, Any]:
        try:
            data = await asyncio.to_thread(_read_taiyi_sync)
        except Exception as exc:  # noqa: BLE001
            data = {"ok": False, "error": f"{type(exc).__name__}: {str(exc)[:120]}"}
        if not data.get("ok"):
            return {
                "incidents": [],
                "workflows": [],
                "quiet": True,
                "source": TAIYI_SOURCE,
                "fetched_at": _now_ms(),
                "error": data.get("error") or "太医数据不可读",
            }
        actions_map: dict[str, list[dict[str, Any]]] = {}
        for a in data.get("actions") or []:
            actions_map.setdefault(str(a.get("incident_id")), []).append(a)
        incidents = [_map_incident(inc, actions_map) for inc in data.get("incidents") or []]
        workflows = [_map_workflow(wf) for wf in data.get("workflows") or []]
        quiet = not any(not i.get("resolved") for i in incidents)
        return {
            "incidents": incidents,
            "workflows": workflows,
            "quiet": quiet,
            "source": TAIYI_SOURCE,
            "fetched_at": _now_ms(),
        }

    return await _cached("ops_incidents", load)


def _read_single_incident(incident_id: str) -> tuple[dict[str, Any] | None, str | None]:
    db_path = Path(TAIYI_DB)
    if not db_path.exists():
        return None, "taiyi_db_missing"
    try:
        con = sqlite3.connect(f"file:{db_path}?mode=ro&immutable=1", uri=True, timeout=2)
        con.row_factory = sqlite3.Row
        try:
            row = con.execute("select id, status from incidents where id=?", (incident_id,)).fetchone()
        finally:
            con.close()
        return (dict(row) if row else None), None
    except Exception as exc:  # noqa: BLE001
        return None, f"taiyi_db_error:{type(exc).__name__}"


def _build_resolve_command(incident_id: str, note: str) -> str:
    """构造太医结案命令：id/note 均经严格校验 + shlex.quote，防注入。"""
    return f"/opt/taiyi/bin/taiyi incident resolve {shlex.quote(incident_id)} --note {shlex.quote(note)}"


async def resolve_incident(incident_id: str, note: Any, confirm: Any) -> tuple[dict[str, Any], int]:
    if not INCIDENT_ID_RE.match(incident_id or ""):
        return {"ok": False, "error": "invalid_incident_id"}, 400
    if confirm is not True:
        return {"ok": False, "need_confirm": True}, 400
    note_s = str(note or "").strip()
    if not note_s:
        return {"ok": False, "error": "note_required", "detail": "必须填写结案说明"}, 400
    if len(note_s) > 500:
        return {"ok": False, "error": "note_too_long", "detail": "结案说明最长 500 字"}, 400
    row, err = await asyncio.to_thread(_read_single_incident, incident_id)
    if err:
        return {"ok": False, "error": "taiyi_db_unavailable", "detail": err}, 503
    if not row:
        return {"ok": False, "error": "incident_not_found"}, 404
    if str(row.get("status") or "") == "resolved":
        return {"ok": False, "error": "incident_already_resolved"}, 409
    cmd = _build_resolve_command(incident_id, note_s)
    try:
        rc, out, errout = await ssh_server(cmd, timeout=15.0)
    except Exception as exc:  # noqa: BLE001
        _audit_action("incident_resolve", incident_id, f"failed:{type(exc).__name__}")
        return {"ok": False, "error": "resolve_failed", "detail": f"{type(exc).__name__}: {str(exc)[:120]}"}, 502
    output = (out or errout or "").strip()[:2000]
    if rc != 0:
        _audit_action("incident_resolve", incident_id, f"failed:rc={rc}")
        return {"ok": False, "error": "resolve_failed", "output": output, "exit_code": rc}, 502
    _audit_action("incident_resolve", incident_id, "ok")
    return {"ok": True, "output": output}, 200


# ---------------------------------------------------------------------------
# attention（合并太医 + 可选 notifications_provider）
# ---------------------------------------------------------------------------
async def attention(notifications_provider: Callable[[], Any] | None = None) -> dict[str, Any]:
    data = await ops_incidents()
    items: list[dict[str, Any]] = []

    for inc in data.get("incidents") or []:
        if inc.get("resolved"):
            continue
        actions_str = [
            f"{a.get('action_id') or 'action'}: {a.get('status') or 'unknown'}"
            for a in inc.get("actions") or []
        ]
        items.append({
            "id": inc.get("id"),
            "source": "taiyi",
            "kind": "incident",
            "severity": inc.get("severity") or "info",
            "title": inc.get("title") or "",
            "what": inc.get("what_happened") or "",
            "impact": inc.get("impact") or "",
            "resolved": False,
            "taiyi_actions": actions_str,
            "need_user": bool(inc.get("need_user")),
            "how_to_handle": inc.get("how_to_handle") or "",
            "target": inc.get("target") or {"type": "incident", "id": inc.get("id")},
            "ts": _to_ms((inc.get("timestamps") or {}).get("last_seen") or (inc.get("timestamps") or {}).get("updated_at")),
        })

    for wf in data.get("workflows") or []:
        if str(wf.get("status") or "") != "blocked" and not wf.get("blocked_reason"):
            continue
        name = str(wf.get("name") or "workflow")
        items.append({
            "id": f"taiyi-workflow-{name}",
            "source": "taiyi",
            "kind": "task",
            "severity": "medium",
            "title": f"工作流阻塞：{name}",
            "what": wf.get("blocked_reason") or "工作流处于阻塞状态",
            "impact": "",
            "resolved": False,
            "taiyi_actions": [],
            "need_user": True,
            "how_to_handle": wf.get("next_action") or "等待用户处理",
            "target": {"type": "workflow", "id": name},
            "ts": _to_ms(wf.get("updated_at")),
        })

    if notifications_provider is not None:
        try:
            res = notifications_provider()
            if inspect.isawaitable(res):
                res = await res
            raw_items = res.get("items") if isinstance(res, dict) else []
            for n in raw_items or []:
                if not isinstance(n, dict):
                    continue
                nid = n.get("id")
                if not nid:
                    continue
                kind_raw = str(n.get("kind") or "info").lower()
                unread = bool(n.get("unread"))
                if kind_raw in ("info", "success") and not unread:
                    continue
                src = str(n.get("source") or n.get("agent") or "nexus")
                if src not in ("taiyi", "nexus", "dsh", "hermes"):
                    src = "nexus"
                if kind_raw in ("incident", "alert", "task", "message"):
                    kind = kind_raw
                elif kind_raw in ("warning", "error", "warn", "fail", "failed"):
                    kind = "alert"
                else:
                    kind = "message"
                target = n.get("target")
                if not isinstance(target, dict) or "type" not in target or "id" not in target:
                    target = {"type": kind, "id": str(nid)}
                taiyi_actions = n.get("taiyi_actions")
                if not isinstance(taiyi_actions, list):
                    taiyi_actions = []
                if "need_user" in n:
                    need_user = bool(n.get("need_user"))
                else:
                    need_user = kind in ("alert", "incident") or unread
                items.append({
                    "id": str(nid),
                    "source": src,
                    "kind": kind,
                    "severity": n.get("severity") or ("high" if kind in ("incident", "alert") else "info"),
                    "title": n.get("title") or ("DSH 通知" if src == "dsh" else "通知"),
                    "what": n.get("detail") or n.get("what") or "",
                    "impact": n.get("impact") or "",
                    "resolved": bool(n.get("resolved", False)),
                    "taiyi_actions": taiyi_actions,
                    "need_user": need_user,
                    "how_to_handle": n.get("how_to_handle") or "打开运维/消息中心查看详情",
                    "target": target,
                    "ts": n.get("time") or n.get("ts") or _now_ms(),
                })
        except Exception as exc:  # noqa: BLE001
            LOG.warning("notifications_provider failed: %s", type(exc).__name__)

    # 去重（保留先出现的），排序：需用户处理优先，再按时间倒序
    seen: set[str] = set()
    deduped: list[dict[str, Any]] = []
    for it in items:
        iid = str(it.get("id") or "")
        if not iid or iid in seen:
            continue
        seen.add(iid)
        deduped.append(it)
    deduped.sort(key=lambda x: (0 if x.get("need_user") else 1, -(x.get("ts") or 0)))
    return {
        "items": deduped,
        "count": len(deduped),
        "quiet": len(deduped) == 0,
        "fetched_at": _now_ms(),
    }


# ---------------------------------------------------------------------------
# FastAPI Router
# ---------------------------------------------------------------------------
def build_router(
    auth_dependency: Callable[[Request], Any] | None = None,
    emit_event: Callable[..., Any] | None = None,
    notifications_provider: Callable[[], Any] | None = None,
) -> APIRouter:
    """构建设备中心 + 运维路由。

    auth_dependency: 鉴权依赖（如 server.require_auth）；None 表示不附加（测试/内嵌）。
    emit_event: 预留事件回调（当前契约事件无设备类事件，不伪造事件）。
    notifications_provider: 可选 async 回调，返回 /api/notifications 结构（含 items），用于合并 attention。
    """
    deps = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter(tags=["device-ops"], dependencies=deps)
    _emit_event = emit_event  # 保留，供后续事件扩展

    # ---- 云服务器 ----
    @router.get("/api/devices/server/panel")
    async def api_server_panel():
        try:
            return await server_panel()
        except Exception as exc:  # noqa: BLE001
            LOG.exception("server panel failed")
            panel = _server_panel_skeleton()
            panel["error"] = f"{type(exc).__name__}: {str(exc)[:120]}"
            return panel

    @router.get("/api/devices/server/containers/{name}/logs")
    async def api_container_logs(name: str, tail: int = 100):
        try:
            res = await container_logs(name, tail)
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"name": name, "logs": "", "error": f"{type(exc).__name__}: {str(exc)[:120]}"}, status_code=200)
        if res.get("error") == "invalid_container_name":
            return JSONResponse({"error": "invalid_container_name", "detail": "容器名非法"}, status_code=400)
        return res

    @router.post("/api/devices/server/action")
    async def api_server_action(request: Request):
        try:
            body = await _read_json_body(request)
            action = str(body.get("action") or "")
            target = str(body.get("target") or "")
            confirm = body.get("confirm")
            note = str(body.get("note") or "")
            if action not in ACTION_VERBS:
                return JSONResponse({"ok": False, "error": "unknown_action"}, status_code=400)
            if not CONTAINER_RE.match(target):
                return JSONResponse({"ok": False, "error": "invalid_target", "detail": "容器名非法"}, status_code=400)
            if confirm is not True:
                return _need_confirm_response(200)
            # 白名单在解锁/执行之前校验；非白名单直接拒绝
            if target not in _server_actions_allowed():
                _audit_action(action, target, "rejected:not_in_whitelist")
                return JSONResponse({"ok": False, "error": "target_not_allowed"}, status_code=403)
            guard = _elevation_guard(request)
            if guard is not None:
                _audit_action(action, target, "rejected:elevation_required")
                return guard
            res, code = await server_action(action, target, confirm, note)
            return JSONResponse(res, status_code=code)
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"ok": False, "error": "action_failed", "detail": f"{type(exc).__name__}"}, status_code=502)

    # ---- Mac ----
    @router.get("/api/devices/mac/panel")
    async def api_mac_panel():
        try:
            return await mac_panel()
        except Exception as exc:  # noqa: BLE001
            LOG.exception("mac panel failed")
            panel = _mac_panel_skeleton()
            panel["error"] = f"{type(exc).__name__}: {str(exc)[:120]}"
            return panel

    @router.get("/api/devices/mac/directories")
    async def api_mac_directories(path: str = ""):
        try:
            res = await _run_mac_file_op("list", {"path": path})
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"error": "mac_unreachable", "detail": type(exc).__name__}, status_code=503)
        if not res.get("ok"):
            return _mac_file_error(res)
        return {"path": res.get("path"), "parent": res.get("parent"),
                "dirs": res.get("dirs") or [], "files": res.get("files") or []}

    @router.get("/api/devices/mac/files")
    async def api_mac_files(path: str = ""):
        if not path:
            return JSONResponse({"error": "path_required"}, status_code=400)
        try:
            res = await _run_mac_file_op("read", {"path": path})
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"error": "mac_unreachable", "detail": type(exc).__name__}, status_code=503)
        if not res.get("ok"):
            return _mac_file_error(res)
        return {
            "path": res.get("path"), "name": res.get("name"), "size": res.get("size"),
            "mime": res.get("mime"), "content": res.get("content", ""),
            "encoding": "utf-8", "truncated": bool(res.get("truncated")),
        }

    @router.post("/api/devices/mac/files/upload")
    async def api_mac_upload(request: Request):
        try:
            body = await _read_json_body(request)
        except Exception:  # noqa: BLE001
            return JSONResponse({"error": "invalid_json"}, status_code=400)
        name = body.get("name")
        content_b64 = body.get("content_base64")
        if not isinstance(name, str) or not name or len(name) > 200 or any(ch in name for ch in ("/", "\\", "\x00")) or name in (".", "..") or name.startswith(".") or any(ord(ch) < 32 for ch in name):
            return JSONResponse({"error": "invalid_name", "detail": "文件名非法"}, status_code=400)
        if not isinstance(content_b64, str):
            return JSONResponse({"error": "invalid_base64"}, status_code=400)
        try:
            decoded = base64.b64decode(content_b64, validate=True)
        except Exception:
            return JSONResponse({"error": "invalid_base64", "detail": "content_base64 非法"}, status_code=400)
        if len(decoded) > 20 * 1024 * 1024:
            return JSONResponse({"error": "too_large", "detail": "文件超过 20MB"}, status_code=400)
        try:
            res = await _run_mac_file_op("upload", {"name": name, "content_base64": content_b64})
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"error": "mac_unreachable", "detail": type(exc).__name__}, status_code=503)
        if not res.get("ok"):
            return _mac_file_error(res)
        return {"ok": True, "path": res.get("path"), "size": res.get("size")}

    @router.get("/api/devices/mac/files/download")
    async def api_mac_download(path: str = ""):
        if not path:
            return JSONResponse({"error": "path_required"}, status_code=400)
        try:
            res = await _run_mac_file_op("download", {"path": path})
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"error": "mac_unreachable", "detail": type(exc).__name__}, status_code=503)
        if not res.get("ok"):
            return _mac_file_error(res)
        try:
            data = base64.b64decode(res.get("content_base64") or "", validate=True)
        except Exception:
            return JSONResponse({"error": "bad_response", "detail": "下载内容解码失败"}, status_code=502)
        try:
            fd, tmp_path = tempfile.mkstemp(prefix="nexus-mac-dl-")
            with os.fdopen(fd, "wb") as fh:
                fh.write(data)
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"error": "download_failed", "detail": type(exc).__name__}, status_code=502)
        filename = str(res.get("name") or "download")
        media_type = str(res.get("mime") or "application/octet-stream")
        return FileResponse(
            tmp_path,
            media_type=media_type,
            filename=filename,
            background=BackgroundTask(_safe_unlink, tmp_path),
            headers={"Content-Disposition": f"attachment; filename*=UTF-8''{quote(filename)}"},
        )

    @router.post("/api/devices/mac/action")
    async def api_mac_action(request: Request):
        try:
            body = await _read_json_body(request)
            action = str(body.get("action") or "")
            confirm = body.get("confirm")
            if action not in MAC_ACTIONS_ALLOWED:
                return JSONResponse({"ok": False, "error": "action_not_allowed", "detail": "仅支持 bridge_restart"}, status_code=403)
            if confirm is not True:
                return _need_confirm_response(200)
            guard = _elevation_guard(request)
            if guard is not None:
                _audit_action("mac_bridge_restart", "com.dsh.bridge", "rejected:elevation_required")
                return guard
            cmd = (
                'set -e; B="$HOME/.dsh/bridge/bridge.py"; '
                'if [ ! -f "$B" ]; then echo "bridge.py missing" >&2; exit 4; fi; '
                'cp -p "$B" "$B.bak-$(date +%Y%m%d-%H%M%S)"; '
                'if ! launchctl kickstart -k gui/$(id -u)/com.dsh.bridge; then '
                'bash "$HOME/.dsh/bridge/restart_bridge.sh"; fi'
            )
            try:
                rc, out, err = await ssh_mac(cmd, timeout=15.0)
            except Exception as exc:  # noqa: BLE001
                _audit_action("mac_bridge_restart", "com.dsh.bridge", f"failed:{type(exc).__name__}")
                return JSONResponse({"ok": False, "error": "action_failed", "detail": type(exc).__name__}, status_code=502)
            output = (out or err or "").strip()[:500]
            if rc != 0:
                _audit_action("mac_bridge_restart", "com.dsh.bridge", f"failed:rc={rc}")
                return JSONResponse({"ok": False, "error": "action_failed", "detail": _redact(output, 200), "exit_code": rc}, status_code=502)
            _audit_action("mac_bridge_restart", "com.dsh.bridge", "ok")
            return {"ok": True, "result": {"action": "bridge_restart", "target": "com.dsh.bridge", "output": output, "exit_code": 0}}
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"ok": False, "error": "action_failed", "detail": type(exc).__name__}, status_code=502)

    # ---- 其他设备（必须放在 mac/server 特定路由之后）----
    @router.get("/api/devices/{device_id}/panel")
    async def api_device_panel(device_id: str):
        if device_id not in ("zero", "mitv", "c152", "p4x"):
            return JSONResponse({"error": "device_not_found", "detail": "仅支持 zero|mitv|c152|p4x"}, status_code=404)
        try:
            data = await device_panel(device_id)
            return {"device": data}
        except Exception as exc:  # noqa: BLE001
            return {"device": {
                "id": device_id, "name": device_id, "online": False, "status": "offline",
                "summary": f"探测失败：{type(exc).__name__}", "detail": {"error": str(exc)[:120]},
                "capabilities": [], "source": "", "fetched_at": _now_ms(),
            }}

    # ---- 运维 / 消息 ----
    @router.get("/api/ops/incidents")
    async def api_ops_incidents():
        try:
            return await ops_incidents()
        except Exception as exc:  # noqa: BLE001
            return {"incidents": [], "workflows": [], "quiet": True, "source": TAIYI_SOURCE,
                    "fetched_at": _now_ms(), "error": f"{type(exc).__name__}: {str(exc)[:120]}"}

    @router.post("/api/ops/incidents/{incident_id}/resolve")
    async def api_resolve_incident(incident_id: str, request: Request):
        try:
            if not INCIDENT_ID_RE.match(incident_id or ""):
                return JSONResponse({"ok": False, "error": "invalid_incident_id"}, status_code=400)
            body = await _read_json_body(request)
            confirm = body.get("confirm")
            note = body.get("note")
            if confirm is not True:
                return _need_confirm_response(400)
            if not str(note or "").strip():
                return JSONResponse({"ok": False, "error": "note_required", "detail": "必须填写结案说明"}, status_code=400)
            guard = _elevation_guard(request)
            if guard is not None:
                _audit_action("incident_resolve", incident_id, "rejected:elevation_required")
                return guard
            res, code = await resolve_incident(incident_id, note, confirm)
            return JSONResponse(res, status_code=code)
        except Exception as exc:  # noqa: BLE001
            return JSONResponse({"ok": False, "error": "resolve_failed", "detail": type(exc).__name__}, status_code=502)

    @router.get("/api/attention")
    async def api_attention():
        try:
            return await attention(notifications_provider)
        except Exception as exc:  # noqa: BLE001
            return {"items": [], "count": 0, "quiet": True, "fetched_at": _now_ms(),
                    "error": f"{type(exc).__name__}: {str(exc)[:120]}"}

    return router
