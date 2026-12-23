#!/usr/bin/env python3
"""Nexus v0.3.1 Codex 接入只读探测。

默认只做只读检查（SSH 版本/登录态/配置/守护进程/网关/网络/ARK 端点可达性），
不调用模型。加 `--live` 后追加最小真实调用：
  - ARK chat/completions 与 responses 各一次（约几十 tokens，key 从本地 600 文件读取）
  - Codex app-server 一次只读 ephemeral 轮次（"Reply with exactly: NEXUS_PROBE_OK"）

输出 results/codex_probe_v031.json；永不写入密钥/令牌/邮箱。凭据只从本地文件
或远端 Codex 自己的登录态读取，不传给第三方，不打印。
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import socket
import stat
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from prototype.adapters.codex_adapter import (  # noqa: E402
    CodexAdapter,
    CodexSettings,
    sanitize,
)

ARK_NOTE = Path("/opt/data/.codex_ark_connect.md")
ARK_BASE_DEFAULT = "https://ark.cn-beijing.volces.com/api/v3"
EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+")
SECRET_RE = re.compile(
    r"(?i)(sk-[A-Za-z0-9_\-]{8,}|ark-[A-Za-z0-9_\-]{8,}|Bearer\s+\S+)"
)
HTTP_UA = "nexus-codex-probe/0.3.1"


def now_cst() -> str:
    return datetime.datetime.now(
        datetime.timezone(datetime.timedelta(hours=8))
    ).isoformat(timespec="seconds")


def scrub(text: Any, secrets: list[str] | None = None, limit: int = 400) -> str:
    s = str(text or "")
    for sec in secrets or []:
        if sec:
            s = s.replace(sec, "<redacted>")
    s = EMAIL_RE.sub("<email>", s)
    s = SECRET_RE.sub("<redacted>", s)
    return s[:limit]


def scrub_tree(obj: Any, secrets: list[str]) -> Any:
    if isinstance(obj, str):
        return scrub(obj, secrets, limit=2000)
    if isinstance(obj, list):
        return [scrub_tree(x, secrets) for x in obj]
    if isinstance(obj, dict):
        return {k: scrub_tree(v, secrets) for k, v in obj.items()}
    return obj


def run(cmd: list[str], timeout: float = 30.0, input_text: str | None = None,
        env: dict[str, str] | None = None) -> dict[str, Any]:
    try:
        p = subprocess.run(
            cmd,
            input=input_text,
            capture_output=True,
            text=True,
            timeout=timeout,
            env=env,
            encoding="utf-8",
            errors="replace",
        )
        return {"rc": p.returncode, "out": p.stdout or "", "err": p.stderr or ""}
    except subprocess.TimeoutExpired:
        return {"rc": 124, "out": "", "err": "timeout"}
    except OSError as exc:
        return {"rc": 127, "out": "", "err": type(exc).__name__}


def https_status(url: str, timeout: float = 8.0) -> dict[str, Any]:
    req = urllib.request.Request(url, headers={"User-Agent": HTTP_UA})
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            r.read(1)
            return {"ok": True, "status": r.status, "ms": int((time.time() - t) * 1000)}
    except urllib.error.HTTPError as e:
        return {"ok": False, "status": e.code, "ms": int((time.time() - t) * 1000)}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "status": None, "ms": int((time.time() - t) * 1000),
                "error": type(exc).__name__}


# ---------------------------------------------------------------------------
# 本地 / ARK 配置
# ---------------------------------------------------------------------------
def read_ark_note() -> tuple[dict[str, Any], str | None]:
    if not ARK_NOTE.is_file():
        return {"path": str(ARK_NOTE), "exists": False, "key_present": False}, None
    try:
        text = ARK_NOTE.read_text(encoding="utf-8", errors="replace")
        mode = oct(stat.S_IMODE(ARK_NOTE.stat().st_mode))
    except OSError as exc:
        return {"path": str(ARK_NOTE), "exists": True, "error": type(exc).__name__}, None
    key_m = re.search(r"API Key:\s*(\S+)", text)
    model_m = re.search(r"Model:\s*(\S+)", text)
    base_m = re.search(r"Base URL:\s*(\S+)", text)
    key = key_m.group(1) if key_m else None
    meta: dict[str, Any] = {
        "path": str(ARK_NOTE),
        "exists": True,
        "mode": mode,
        "key_present": bool(key),
        "key_length": len(key) if key else 0,
        "key_is_ark_prefix": bool(key and key.startswith("ark-")),
        "base_url": base_m.group(1) if base_m else ARK_BASE_DEFAULT,
        "model": model_m.group(1) if model_m else None,
    }
    try:
        other = Path("/opt/data/.ark_ds4vf_key").read_bytes().strip()
        meta["key_matches_ark_ds4vf_key"] = bool(
            key and hashlib.sha256(key.encode()).digest() == hashlib.sha256(other).digest()
        )
    except OSError:
        meta["key_matches_ark_ds4vf_key"] = None
    return meta, key


def probe_local() -> dict[str, Any]:
    relevant = sorted(
        k for k in os.environ
        if re.search(r"(?i)codex|openai|ark|api_key|token", k)
    )
    proxy_keys = sorted(k for k in os.environ if "proxy" in k.lower())
    common = [
        "/usr/local/bin/codex",
        "/usr/bin/codex",
        "/opt/data/home/.local/bin/codex",
        str(Path.home() / ".local/bin/codex"),
    ]
    ark_meta, _ = read_ark_note()
    return {
        "hostname": socket.gethostname(),
        "codex_cli_in_path": shutil.which("codex"),
        "codex_cli_common_paths": [p for p in common if Path(p).exists()],
        "codex_home_exists": (Path.home() / ".codex").exists(),
        "codex_home": str(Path.home() / ".codex"),
        "env_relevant_keys": relevant,
        "openai_api_key_env_present": "OPENAI_API_KEY" in os.environ,
        "ark_api_key_env_present": "ARK_API_KEY" in os.environ,
        "proxy_env_keys": proxy_keys,
        "ark_note": ark_meta,
    }


def probe_container_network() -> dict[str, Any]:
    return {
        "ark_models_unauth": https_status(ARK_BASE_DEFAULT + "/models"),
        "openai_models_unauth": https_status("https://api.openai.com/v1/models"),
    }


def _http_json(url: str, payload: dict[str, Any], key: str, timeout: float = 30.0) -> dict[str, Any]:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={
            "Authorization": "Bearer " + key,
            "Content-Type": "application/json",
            "User-Agent": HTTP_UA,
        },
        method="POST",
    )
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            body = r.read().decode("utf-8", "replace")
            obj = json.loads(body)
            return {"ok": True, "status": r.status, "json": obj,
                    "ms": int((time.time() - t) * 1000)}
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")[:300]
        return {"ok": False, "status": e.code, "error": scrub(body, [key], 200),
                "ms": int((time.time() - t) * 1000)}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "status": None,
                "error": scrub(f"{type(exc).__name__}: {exc}", [key], 200),
                "ms": int((time.time() - t) * 1000)}


def _responses_text(obj: dict[str, Any]) -> str:
    texts: list[str] = []
    for item in obj.get("output") or []:
        if isinstance(item, dict) and item.get("type") == "message":
            for c in item.get("content") or []:
                if isinstance(c, dict) and isinstance(c.get("text"), str):
                    texts.append(c["text"])
    if not texts and isinstance(obj.get("output_text"), str):
        texts.append(obj["output_text"])
    return "".join(texts)


def probe_ark_live(model: str, base_url: str, key: str) -> dict[str, Any]:
    out: dict[str, Any] = {"model": model, "base_url": base_url}
    chat = _http_json(
        base_url.rstrip("/") + "/chat/completions",
        {
            "model": model,
            "messages": [{"role": "user", "content": "Reply with exactly: ARK_OK"}],
            "max_tokens": 32,
            "thinking": {"type": "disabled"},
        },
        key,
    )
    if chat.get("ok"):
        obj = chat["json"]
        content = ""
        try:
            content = obj["choices"][0]["message"]["content"]
        except Exception:  # noqa: BLE001
            content = ""
        usage = obj.get("usage") or {}
        out["chat_completions"] = {
            "ok": True,
            "http_status": chat["status"],
            "latency_ms": chat["ms"],
            "reply": scrub(content, [key], 60),
            "reply_exact": str(content).strip() == "ARK_OK",
            "total_tokens": usage.get("total_tokens"),
        }
    else:
        out["chat_completions"] = {
            "ok": False, "http_status": chat.get("status"),
            "latency_ms": chat.get("ms"), "error": chat.get("error"),
        }
    resp = _http_json(
        base_url.rstrip("/") + "/responses",
        {
            "model": model,
            "input": "Reply with exactly: ARK_OK",
            "max_output_tokens": 256,
        },
        key,
    )
    if resp.get("ok"):
        obj = resp["json"]
        text = _responses_text(obj)
        usage = obj.get("usage") or {}
        out["responses"] = {
            "ok": True,
            "http_status": resp["status"],
            "latency_ms": resp["ms"],
            "reply": scrub(text, [key], 80),
            "reply_exact": text.strip() == "ARK_OK",
            "total_tokens": usage.get("total_tokens"),
        }
    else:
        out["responses"] = {
            "ok": False, "http_status": resp.get("status"),
            "latency_ms": resp.get("ms"), "error": resp.get("error"),
        }
    return out


# ---------------------------------------------------------------------------
# VPS / Mac 只读探测（远端 Python 脚本，输出 JSON）
# ---------------------------------------------------------------------------
VPS_SCRIPT = r'''
import json, os, re, subprocess, urllib.request, urllib.error

def clean(s, limit=200):
    s = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+", "<email>", str(s or ""))
    s = re.sub(r"(?i)(sk-[A-Za-z0-9_-]{8,}|ark-[A-Za-z0-9_-]{8,}|Bearer\s+\S+)", "<redacted>", s)
    return " ".join(s.split())[:limit]

def run(argv, timeout=15, env=None):
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, env=env)
        return p.returncode, p.stdout or "", p.stderr or ""
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"
    except Exception as e:
        return 127, "", type(e).__name__

codex = "/usr/local/bin/codex"
out = {"ssh_ok": True}
out["codex_path"] = codex if os.path.isfile(codex) else None
if out["codex_path"]:
    rc, so, se = run([codex, "--version"], 10)
    out["version"] = (so or se).strip().splitlines()[0] if (so or se).strip() else None
    rc, so, se = run([codex, "login", "status"], 10)
    login = clean((so or se).strip(), 160)
    low = login.lower()
    out["login_status"] = ("chatgpt" if "chatgpt" in low else
                           "api_key" if "api key" in low else
                           "not_logged_in" if "not logged" in low else login)
else:
    out["version"] = None
    out["login_status"] = None

auth = None
try:
    auth = json.load(open("/root/.codex/auth.json"))
except Exception:
    pass
if isinstance(auth, dict):
    out["auth"] = {
        "auth_mode": auth.get("auth_mode"),
        "has_openai_api_key": bool(auth.get("OPENAI_API_KEY")),
        "has_tokens": bool(isinstance(auth.get("tokens"), dict) and auth.get("tokens")),
        "token_fields": sorted((auth.get("tokens") or {}).keys()) if isinstance(auth.get("tokens"), dict) else [],
        "has_last_refresh": bool(auth.get("last_refresh")),
    }
else:
    out["auth"] = {"present": False}

try:
    cfg = open("/root/.codex/config.toml", encoding="utf-8", errors="replace").read()
    m = re.search(r'(?m)^\s*model\s*=\s*"([^"]+)"', cfg)
    mp = re.search(r'(?m)^\s*model_provider\s*=\s*"([^"]+)"', cfg)
    providers = re.findall(r'(?m)^\s*\[model_providers\.([A-Za-z0-9_-]+)\]', cfg)
    out["config"] = {
        "model": m.group(1) if m else None,
        "model_provider_default": mp.group(1) if mp else "openai",
        "model_providers": providers,
    }
except Exception:
    out["config"] = {"present": False}

rc, so, se = run([codex, "app-server", "daemon", "version"], 15)
try:
    d = json.loads(so.strip())
    out["daemon"] = {k: d.get(k) for k in ("status", "backend", "managedCodexVersion", "appServerVersion", "cliVersion")}
    out["daemon"]["socket_exists"] = bool(os.path.exists(d.get("socketPath", "")))
except Exception:
    out["daemon"] = {"status": "unknown", "error": clean((so + " " + se).strip(), 160)}

proxy = "http://127.0.0.1:7893"
out["proxy_env"] = {}
daemon_proxy = None
for pid in os.listdir("/proc"):
    if not pid.isdigit():
        continue
    try:
        cmd = open(f"/proc/{pid}/cmdline", "rb").read().replace(b"\0", b" ").decode("utf-8", "replace")
    except Exception:
        continue
    if "codex" in cmd and "app-server" in cmd and "remote-control" in cmd:
        try:
            env = open(f"/proc/{pid}/environ", "rb").read().split(b"\0")
            for item in env:
                if item.startswith(b"HTTPS_PROXY="):
                    daemon_proxy = item.split(b"=", 1)[1].decode("utf-8", "replace")
        except Exception:
            pass
        break
if daemon_proxy:
    proxy = daemon_proxy
for k in ("HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY"):
    out["proxy_env"][k] = bool(os.environ.get(k))

def curl_code(url, use_proxy=None, timeout=6):
    argv = ["curl", "-sS", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", str(timeout)]
    if use_proxy:
        argv += ["-x", use_proxy]
    argv.append(url)
    rc, so, se = run(argv, timeout + 4)
    return (so.strip() or f"err_rc{rc}")[:20]

out["network"] = {
    "chatgpt_direct": curl_code("https://chatgpt.com/"),
    "chatgpt_via_proxy": curl_code("https://chatgpt.com/", proxy),
    "ark_models_unauth": curl_code("https://ark.cn-beijing.volces.com/api/v3/models"),
    "use_proxy_for_checks": proxy,
}

try:
    env = os.environ.copy()
    env.update({"HTTPS_PROXY": proxy, "HTTP_PROXY": proxy, "ALL_PROXY": proxy})
    rc, so, se = run([codex, "cloud", "list"], 20, env)
    out["codex_cloud_list"] = {
        "rc": rc,
        "summary": clean((so or se).strip(), 160),
        "ok": rc == 0,
    }
except Exception as e:
    out["codex_cloud_list"] = {"ok": False, "error": type(e).__name__}

# gateway 只读（不带 token）
gw_code = None
try:
    urllib.request.urlopen("http://127.0.0.1:8651/health", timeout=3).read(1)
    gw_code = 200
except urllib.error.HTTPError as e:
    gw_code = e.code
except Exception as e:
    gw_code = "err:" + type(e).__name__
out["gateway"] = {
    "script_exists": os.path.isfile("/opt/c152-codex-gateway/codex_gateway.py"),
    "health_without_token": gw_code,
    "auth_required": gw_code == 401,
}

# 进程计数（不返回命令行）
app_procs = 0
for pid in os.listdir("/proc"):
    if not pid.isdigit():
        continue
    try:
        cmd = open(f"/proc/{pid}/cmdline", "rb").read().replace(b"\0", b" ").decode("utf-8", "replace")
    except Exception:
        continue
    if "codex" in cmd and "app-server" in cmd:
        app_procs += 1
out["app_server_processes"] = app_procs
print(json.dumps(out, ensure_ascii=False))
'''

MAC_SCRIPT = r'''
import json, os, re, subprocess, urllib.request

def clean(s, limit=200):
    s = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+", "<email>", str(s or ""))
    s = re.sub(r"(?i)(sk-[A-Za-z0-9_-]{8,}|ark-[A-Za-z0-9_-]{8,}|Bearer\s+\S+)", "<redacted>", s)
    return " ".join(s.split())[:limit]

def run(argv, timeout=15, env=None):
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, env=env)
        return p.returncode, p.stdout or "", p.stderr or ""
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"
    except Exception as e:
        return 127, "", type(e).__name__

home = os.path.expanduser("~")
codex = os.path.join(home, ".local/bin/codex")
out = {"ssh_ok": True}
out["codex_path"] = codex if os.path.exists(codex) else None
if out["codex_path"]:
    rc, so, se = run([codex, "--version"], 10)
    out["version"] = (so or se).strip().splitlines()[0] if (so or se).strip() else None
    rc, so, se = run([codex, "login", "status"], 10)
    login = clean((so or se).strip(), 160)
    low = login.lower()
    out["login_status"] = ("chatgpt" if "chatgpt" in low else
                           "api_key" if "api key" in low else
                           "not_logged_in" if "not logged" in low else login)
else:
    out["version"] = None
    out["login_status"] = None

auth = None
try:
    auth = json.load(open(os.path.join(home, ".codex/auth.json")))
except Exception:
    pass
if isinstance(auth, dict):
    out["auth"] = {
        "auth_mode": auth.get("auth_mode"),
        "has_openai_api_key": bool(auth.get("OPENAI_API_KEY")),
        "has_tokens": bool(isinstance(auth.get("tokens"), dict) and auth.get("tokens")),
        "has_last_refresh": bool(auth.get("last_refresh")),
    }
else:
    out["auth"] = {"present": False}

try:
    cfg = open(os.path.join(home, ".codex/config.toml"), encoding="utf-8", errors="replace").read()
    m = re.search(r'(?m)^\s*model\s*=\s*"([^"]+)"', cfg)
    mp = re.search(r'(?m)^\s*model_provider\s*=\s*"([^"]+)"', cfg)
    providers = re.findall(r'(?m)^\s*\[model_providers\.([A-Za-z0-9_-]+)\]', cfg)
    out["config"] = {
        "model": m.group(1) if m else None,
        "model_provider_default": mp.group(1) if mp else "openai",
        "model_providers": providers,
    }
except Exception:
    out["config"] = {"present": False}
out["ark_api_key_env_present"] = bool(os.environ.get("ARK_API_KEY"))

def curl_code(url, use_proxy=None, timeout=6):
    argv = ["curl", "-sS", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", str(timeout)]
    if use_proxy:
        argv += ["-x", use_proxy]
    argv.append(url)
    rc, so, se = run(argv, timeout + 4)
    return (so.strip() or f"err_rc{rc}")[:20]

out["network"] = {
    "chatgpt_via_proxy_7890": curl_code("https://chatgpt.com/", "http://127.0.0.1:7890", 15),
    "ark_models_unauth": curl_code("https://ark.cn-beijing.volces.com/api/v3/models"),
}
# 桌面 App 内置 codex 版本
embedded = "/Applications/ChatGPT.app/Contents/Resources/codex"
if os.path.exists(embedded):
    rc, so, se = run([embedded, "--version"], 10)
    out["desktop_embedded_version"] = (so or se).strip().splitlines()[0] if (so or se).strip() else None

count = 0
rc, so, se = run(["/bin/ps", "aux"], 10)
for line in so.splitlines():
    if "codex" in line and "app-server" in line and "grep" not in line:
        count += 1
out["app_server_processes"] = count
print(json.dumps(out, ensure_ascii=False))
'''


def _ssh_run(argv: list[str], script: str, timeout: float = 70.0) -> dict[str, Any]:
    res = run(argv + ["python3 -"], timeout=timeout, input_text=script)
    if res["rc"] != 0:
        return {"ssh_ok": False, "error": scrub(res["err"] or res["out"], limit=200)}
    try:
        return json.loads(res["out"])
    except json.JSONDecodeError:
        return {"ssh_ok": False, "error": "non-json-response"}


def probe_vps() -> dict[str, Any]:
    s = CodexSettings()
    argv = [
        "ssh", "-i", s.ssh_key, "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=no",
        "-o", f"ConnectTimeout={int(s.connect_timeout)}", s.ssh_target,
    ]
    return _ssh_run(argv, VPS_SCRIPT, timeout=80.0)


def probe_mac() -> dict[str, Any]:
    argv = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "mac"]
    return _ssh_run(argv, MAC_SCRIPT, timeout=60.0)


# ---------------------------------------------------------------------------
# Codex app-server 实测
# ---------------------------------------------------------------------------
def probe_codex_adapter(live: bool) -> dict[str, Any]:
    settings = CodexSettings(ephemeral=True, turn_timeout=180.0)
    adapter = CodexAdapter(settings)
    out: dict[str, Any] = {}
    try:
        h = adapter.health()
        out["health"] = h
        info = adapter.server_info()
        out["initialize"] = {
            "ok": True,
            "user_agent": scrub(info.get("userAgent"), limit=160),
            "platform_os": info.get("platformOs"),
        }
        if not live:
            out["roundtrip"] = {"skipped": "pass --live to run a minimal real turn"}
            return out
        t = time.time()
        ev: list[dict[str, Any]] = []
        thread = adapter.create_session("nexus-codex-probe")
        res = adapter.send_message(
            thread["id"],
            "Reply with exactly: NEXUS_PROBE_OK",
            emit=ev.append,
            timeout=180.0,
        )
        out["roundtrip"] = {
            "ok": True,
            "requested": "Reply with exactly: NEXUS_PROBE_OK",
            "reply": res.get("text"),
            "reply_exact": str(res.get("text") or "").strip() == "NEXUS_PROBE_OK",
            "status": res.get("status"),
            "terminal_event": res.get("terminal_event"),
            "session_id": res.get("session_id"),
            "turn_id": res.get("turn_id"),
            "usage": res.get("usage"),
            "delta_events": sum(1 for e in ev if e.get("type") == "delta"),
            "elapsed_ms": int((time.time() - t) * 1000),
        }
    except Exception as exc:  # noqa: BLE001
        out["error"] = scrub(f"{type(exc).__name__}: {exc}", limit=300)
        out.setdefault("roundtrip", {"ok": False})
    finally:
        adapter.close()
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description="Nexus v0.3.1 Codex 接入只读探测")
    ap.add_argument("--live", action="store_true", help="追加最小真实模型/Codex 往返（消耗少量额度）")
    ap.add_argument(
        "--out",
        default=str(ROOT / "results" / "codex_probe_v031.json"),
        help="输出 JSON 路径",
    )
    args = ap.parse_args()

    secrets: list[str] = []
    ark_meta, ark_key = read_ark_note()
    if ark_key:
        secrets.append(ark_key)

    local = probe_local()
    container_net = probe_container_network()
    vps = probe_vps()
    mac = probe_mac()
    codex_probe = probe_codex_adapter(args.live)
    ark_live: dict[str, Any] | None = None
    if args.live and ark_key:
        ark_live = probe_ark_live(
            ark_meta.get("model") or "", ark_meta.get("base_url") or ARK_BASE_DEFAULT, ark_key
        )

    vps_health_ok = bool(codex_probe.get("health", {}).get("status") == "online")
    roundtrip_ok = bool(codex_probe.get("roundtrip", {}).get("ok"))
    replies_ok = bool(codex_probe.get("roundtrip", {}).get("reply_exact"))
    ark_chat_ok = bool((ark_live or {}).get("chat_completions", {}).get("ok"))
    ark_resp_ok = bool((ark_live or {}).get("responses", {}).get("ok"))

    paths = {
        "local_container_codex_cli": {
            "available": bool(local["codex_cli_in_path"] or local["codex_cli_common_paths"]),
            "detail": "容器内 PATH 与常见路径均无 codex；无 ~/.codex",
        },
        "codex_cli_chatgpt_vps": {
            "available": vps_health_ok,
            "verified": bool(roundtrip_ok and replies_ok),
            "transport": "SSH -> codex app-server --listen stdio:// (JSON-RPC/JSONL)",
            "health": codex_probe.get("health"),
            "roundtrip": codex_probe.get("roundtrip"),
        },
        "codex_cli_chatgpt_mac": {
            "available": bool(mac.get("version") and mac.get("login_status") == "chatgpt"),
            "verified": False,
            "detail": "CLI 0.179.0 已登录 ChatGPT；本轮未用 Mac 做真实轮次",
            "version": mac.get("version"),
            "login_status": mac.get("login_status"),
        },
        "codex_cli_ark_provider": {
            "available": bool(ark_key and mac.get("config", {}).get("model_providers")),
            "verified": False,
            "detail": "Mac config.toml 已定义 volcengine_ark (wire_api=responses, env_key=ARK_API_KEY)，"
                      "但 SSH 环境未见 ARK_API_KEY；跨机注入未由本脚本自动验证",
            "config_providers": mac.get("config", {}).get("model_providers"),
        },
        "ark_openai_compatible_direct": {
            "available": bool(ark_key),
            "verified": bool(args.live and ark_chat_ok and ark_resp_ok),
            "note": "ARK 是模型 API，不是 Codex 智能体；可作 Codex CLI 自定义 provider 或独立模型通道",
            "live": ark_live if args.live else "skipped (--live not set)",
        },
        "openai_api": {
            "available": False,
            "verified": False,
            "detail": "本地无 OPENAI_API_KEY；VPS/Mac auth.json 均 auth_mode=chatgpt 且无 API key；"
                      "未带 key 访问 api.openai.com/v1/models 返回 401",
        },
        "codex_cloud": {
            "available": bool(vps.get("codex_cloud_list", {}).get("ok")),
            "verified": bool(vps.get("codex_cloud_list", {}).get("ok")),
            "detail": vps.get("codex_cloud_list"),
        },
        "existing_vps_gateway_8651": {
            "available": bool(vps.get("gateway", {}).get("script_exists")),
            "verified": False,
            "detail": "C152 任务网关存在且仅 127.0.0.1，未带 token 探测 401；"
                      "容器内无 CODEX_GATEWAY_TOKEN 配置，且它是单任务异步接口",
            "gateway": vps.get("gateway"),
        },
    }

    blockers = []
    if not paths["local_container_codex_cli"]["available"]:
        blockers.append({
            "id": "no_local_codex",
            "detail": "Nexus 容器内无 codex CLI、无 /opt/data/home/.codex；"
                      "适配器必须经 SSH 使用 VPS/Mac 的 Codex",
        })
    if not paths["openai_api"]["available"]:
        blockers.append({
            "id": "no_openai_api_key",
            "detail": "缺 OPENAI_API_KEY；需用户提供或授权开通 API 计费",
        })
    if not (local.get("ark_api_key_env_present") and local.get("openai_api_key_env_present")):
        blockers.append({
            "id": "ark_key_not_env",
            "detail": "ARK 可用 key 只在 /opt/data/.codex_ark_connect.md(600)/.ark_ds4vf_key，"
                      "未注入进程环境；使用需从本地文件注入，不能写入日志",
        })
    if vps.get("network", {}).get("chatgpt_direct") in ("000", "err_rc28") or \
            str(vps.get("network", {}).get("chatgpt_direct", "")).startswith("err"):
        blockers.append({
            "id": "chatgpt_needs_proxy",
            "detail": "VPS 直连 chatgpt 不通；Codex ChatGPT 登录态请求依赖 127.0.0.1:7893 代理",
        })
    if "error" in codex_probe:
        blockers.append({
            "id": "codex_appserver_probe_error",
            "detail": codex_probe.get("error"),
        })

    result = {
        "schema": "nexus.codex_probe.v031",
        "generated_at": now_cst(),
        "mode": {
            "live_llm_calls": bool(args.live),
            "read_only_checks": True,
            "secrets_redacted": True,
        },
        "summary": {
            "verdict": "real_path_verified" if (roundtrip_ok and replies_ok) else
                       ("reachable_unverified" if vps_health_ok else "blocked"),
            "codex_roundtrip_ok": roundtrip_ok,
            "ark_chat_ok": ark_chat_ok if args.live else None,
            "ark_responses_ok": ark_resp_ok if args.live else None,
            "openai_api_key_available": False,
            "container_has_codex": paths["local_container_codex_cli"]["available"],
        },
        "local": local,
        "container_network": container_net,
        "vps": vps,
        "mac": mac,
        "codex_appserver": codex_probe,
        "paths": paths,
        "blockers": blockers,
        "notes": [
            "本文件不含任何 API key、token、cookie、邮箱或 auth.json 原文。",
            "Codex ChatGPT 登录态由远端 Codex 管理；适配器不读取 auth.json。",
            "ARK key 只来自 /opt/data/.codex_ark_connect.md（600），live 模式仅用于本地脚本直连探测。",
        ],
    }
    result = scrub_tree(result, secrets)
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({
        "out": str(out_path),
        "verdict": result["summary"]["verdict"],
        "codex_roundtrip_ok": result["summary"]["codex_roundtrip_ok"],
        "ark_chat_ok": result["summary"]["ark_chat_ok"],
        "ark_responses_ok": result["summary"]["ark_responses_ok"],
        "vps_ssh_ok": vps.get("ssh_ok"),
        "mac_ssh_ok": mac.get("ssh_ok"),
        "blockers": [b["id"] for b in blockers],
    }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
