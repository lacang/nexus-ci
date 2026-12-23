#!/usr/bin/env python3
"""天枢 Nexus v0.3.1 自动化 QA 与生产隔离验证。

原则：
- 对生产 3095 只做只读 GET、登录/登出、SSE 只读回放；不调用设备动作、不 revoke 生产会话。
- 失败锁定、解锁锁定、会话撤销只在临时副本实例（默认 3096，独立 NEXUS_STATE_DIR，
  DSH 指向死端口）上验证，避免把生产 IP 锁死或撤销生产会话。
- 故障注入使用复制出的 server.py + static，NEXUS_DSH_BASE=http://127.0.0.1:1。
- 不修改生产配置、凭据、server.py/app.js/releases；输出 results/qa_v031.json 与 results/isolation_v031.json。
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import signal
import socket
import ssl
import subprocess
import sys
import tempfile
import time
import warnings
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urljoin, urlparse

import httpx

ROOT = Path("/opt/data/nexus")
RESULTS = ROOT / "results"
RELEASES = ROOT / "releases"
PROD_SERVER = ROOT / "prototype" / "server.py"
STATIC_SRC = ROOT / "prototype" / "static"
PROD_SECRET = ROOT / "prototype" / ".state" / "secret"
PASS_FILE = Path(os.environ.get("NEXUS_PASS_FILE", "/opt/data/.nexus_pass"))
QA_BASE = os.environ.get("NEXUS_QA_BASE", "http://127.0.0.1:3095").rstrip("/")
PUBLIC_BASE = os.environ.get("NEXUS_PUBLIC_BASE", "https://120.53.91.20:8082/nexus").rstrip("/")
ISOLATION_PORT = int(os.environ.get("NEXUS_ISOLATION_PORT", "3096"))
PUBLIC_HOST = "120.53.91.20"
DEAD_DSH = "http://127.0.0.1:1"


def now_iso() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def read_password() -> str:
    return PASS_FILE.read_text(encoding="utf-8").strip()


def make_client(base: str, timeout: float = 30.0, connect: float = 8.0, **kw) -> httpx.Client:
    return httpx.Client(base_url=base, timeout=httpx.Timeout(timeout, connect=connect), trust_env=False,
                        follow_redirects=False, **kw)


def login_with_retry(client: httpx.Client, password: str, headers: dict[str, str] | None = None,
                     retries: int = 3, retry_sleep: float = 1.5) -> httpx.Response:
    last: Exception | None = None
    for i in range(retries):
        try:
            return client.post("/api/login", headers=headers or {}, json={"password": password})
        except Exception as exc:
            last = exc
            if i + 1 < retries:
                time.sleep(retry_sleep)
    assert last is not None
    raise last


def short_error(exc: Exception) -> str:
    return f"{type(exc).__name__}: {str(exc)[:160]}"


def safe_json(resp: httpx.Response) -> Any:
    try:
        return resp.json()
    except Exception:
        return None


def elapsed(start: float) -> float:
    return round(time.perf_counter() - start, 3)


def meta(script_started: str) -> dict[str, Any]:
    git_head = git_subject = ""
    try:
        git_head = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "HEAD"], capture_output=True,
                                  text=True, timeout=5).stdout.strip()
        git_subject = subprocess.run(["git", "-C", str(ROOT), "log", "-1", "--format=%s"], capture_output=True,
                                     text=True, timeout=5).stdout.strip()
    except Exception:
        pass
    return {
        "script": "scripts/qa_v031.py",
        "started_at": script_started,
        "finished_at": now_iso(),
        "hostname": socket.gethostname(),
        "cwd": os.getcwd(),
        "python": sys.version.split()[0],
        "python_executable": sys.executable,
        "uname": " ".join(os.uname()),
        "git_head": git_head,
        "git_subject": git_subject,
        "qa_base": QA_BASE,
        "public_base": PUBLIC_BASE,
        "isolation_port": ISOLATION_PORT,
        "isolation_dsh_base": DEAD_DSH,
        "command": " ".join([sys.executable, *sys.argv]),
        "constraints": [
            "未重启/杀死 3095、Hermes、DSH 或其他生产服务",
            "未改生产配置/凭据/server.py/app.js/releases，未 git commit/push",
            "未执行危险设备动作；未 revoke 生产会话",
        ],
    }


def read_secret_candidates() -> dict[str, str]:
    """只在内存中用于泄漏比对，绝不写入结果或日志。"""
    items: dict[str, str] = {}
    files = {
        "nexus_pass": Path("/opt/data/.nexus_pass"),
        "dsh_token": Path("/opt/data/.dsh/mobile-remote/auth-token"),
        "nexus_state_secret": PROD_SECRET,
    }
    for name, path in files.items():
        try:
            val = path.read_text(encoding="utf-8").strip()
            if len(val) >= 8:
                items[name] = val
        except Exception:
            pass
    try:
        for line in Path("/opt/data/.env").read_text(encoding="utf-8").splitlines():
            if line.startswith("API_SERVER_KEY="):
                val = line.split("=", 1)[1].strip().strip('"').strip("'")
                if len(val) >= 8:
                    items["hermes_api_key"] = val
                break
    except Exception:
        pass
    return items


def parse_set_cookie_flags(resp: httpx.Response) -> dict[str, bool]:
    sc = resp.headers.get("set-cookie", "").lower()
    return {
        "httponly": "httponly" in sc,
        "samesite=strict": "samesite=strict" in sc,
        "path=/": "path=/" in sc,
        "secure": "secure" in sc,
    }


# ---------------------------------------------------------------------------
# 生产 QA（只读 + 登录/登出）
# ---------------------------------------------------------------------------

def production_qa(secrets: dict[str, str]) -> tuple[dict[str, Any], list[str], list[str]]:
    out: dict[str, Any] = {}
    failures: list[str] = []
    success_warnings: list[str] = []
    pw = read_password()
    base_is_https = QA_BASE.startswith("https://")

    with make_client(QA_BASE) as c:
        # 未鉴权接口必须 401
        unauth = {}
        for path in ["/api/agents", "/api/tasks", "/api/devices", "/api/projects", "/api/ops",
                     "/api/version", "/api/events/history?limit=1", "/api/events/stream"]:
            try:
                r = c.get(path, timeout=12)
                unauth[path] = r.status_code
                if r.status_code != 401:
                    failures.append(f"未鉴权访问 {path} 返回 {r.status_code}，预期 401")
            except Exception as exc:
                unauth[path] = short_error(exc)
                failures.append(f"未鉴权访问 {path} 异常: {short_error(exc)}")
        out["unauth"] = unauth

        # 伪造 cookie
        with make_client(QA_BASE) as f:
            f.cookies.set("nexus_session", f"{int(time.time()) + 3600}.deadbeef")
            r = f.get("/api/agents")
            out["forged_cookie"] = r.status_code
            if r.status_code != 401:
                failures.append(f"伪造 cookie 返回 {r.status_code}，预期 401")

        # 错误口令：仅 1 次，且使用文档保留网段 XFF，避免把真实/回环 IP 计数推高
        with make_client(QA_BASE) as bad:
            r = bad.post("/api/login", headers={"X-Forwarded-For": "198.51.100.77"},
                         json={"password": "definitely-wrong-qa-v031"})
            out["bad_password"] = r.status_code
            if r.status_code != 401:
                failures.append(f"错误口令返回 {r.status_code}，预期 401")

        # 正常登录
        lr = c.post("/api/login", json={"password": pw})
        out["login"] = lr.status_code
        if lr.status_code != 200:
            failures.append(f"登录返回 {lr.status_code}")
            return out, failures, success_warnings
        data = safe_json(lr) or {}
        csrf = data.get("csrf") or ""
        flags = parse_set_cookie_flags(lr)
        out["cookie_flags"] = flags
        if not csrf:
            failures.append("登录响应缺少 csrf")
        if not flags["httponly"] or not flags["samesite=strict"] or not flags["path=/"]:
            failures.append(f"Cookie 标志不足: {flags}")
        if base_is_https and not flags["secure"]:
            failures.append("HTTPS 入口登录 Cookie 缺少 Secure")
        if not base_is_https:
            success_warnings.append("本地 HTTP 3095 登录 Cookie 非 Secure 属预期；HTTPS 入口 Secure 由 public_https 块验证")

        # /api/me
        me = c.get("/api/me")
        me_j = safe_json(me) or {}
        out["me"] = {"status": me.status_code, "authenticated": me_j.get("authenticated"),
                     "csrf_matches": me_j.get("csrf") == csrf}
        if me.status_code != 200 or not me_j.get("authenticated") or me_j.get("csrf") != csrf:
            failures.append(f"/api/me 校验失败: {me.status_code}")

        # CSRF：缺头 / 错头 -> 403；被拒请求不破坏会话；正确头登出后会话失效
        csrf_res: dict[str, Any] = {}
        r = c.post("/api/security/unlock", json={"password": pw})
        csrf_res["unlock_missing"] = r.status_code
        if r.status_code != 403:
            failures.append(f"unlock 缺少 CSRF 返回 {r.status_code}，预期 403")
        r = c.post("/api/security/unlock", headers={"X-Nexus-CSRF": "wrong-token"}, json={"password": pw})
        csrf_res["unlock_wrong"] = r.status_code
        if r.status_code != 403:
            failures.append(f"unlock 错误 CSRF 返回 {r.status_code}，预期 403")
        r = c.post("/api/logout")
        csrf_res["logout_missing"] = r.status_code
        if r.status_code != 403:
            failures.append(f"logout 缺少 CSRF 返回 {r.status_code}，预期 403")
        r = c.post("/api/logout", headers={"X-Nexus-CSRF": "wrong-token"})
        csrf_res["logout_wrong"] = r.status_code
        if r.status_code != 403:
            failures.append(f"logout 错误 CSRF 返回 {r.status_code}，预期 403")
        r = c.get("/api/agents")
        csrf_res["session_valid_after_rejected_csrf"] = r.status_code
        if r.status_code != 200:
            failures.append(f"被拒 CSRF 请求破坏了会话: {r.status_code}")
        r = c.post("/api/logout", headers={"X-Nexus-CSRF": csrf})
        csrf_res["logout_ok"] = r.status_code
        if r.status_code != 200:
            failures.append(f"正确 CSRF 登出返回 {r.status_code}")
        r = c.get("/api/agents")
        csrf_res["after_logout_agents"] = r.status_code
        if r.status_code != 401:
            failures.append(f"登出后访问 agents 返回 {r.status_code}，预期 401")
        out["csrf"] = csrf_res

    return out, failures, success_warnings


def public_https_qa() -> tuple[dict[str, Any], list[str]]:
    out: dict[str, Any] = {}
    failures: list[str] = []
    pw = read_password()
    try:
        with make_client(PUBLIC_BASE, timeout=35, connect=15) as c:
            h = c.get("/healthz")
            hj = safe_json(h) or {}
            out["healthz"] = {"status": h.status_code, "ok": hj.get("ok"), "service": hj.get("service")}
            if h.status_code != 200 or not hj.get("ok"):
                failures.append(f"公网 HTTPS healthz 异常: {h.status_code}")
            lr = login_with_retry(c, pw)
            flags = parse_set_cookie_flags(lr)
            out["login"] = lr.status_code
            out["cookie_flags"] = flags
            if lr.status_code != 200:
                failures.append(f"公网 HTTPS 登录返回 {lr.status_code}")
                return out, failures
            if not all(flags[k] for k in ("httponly", "samesite=strict", "path=/", "secure")):
                failures.append(f"公网 HTTPS Cookie 标志不足: {flags}")
            csrf = (safe_json(lr) or {}).get("csrf") or ""
            v = c.get("/api/version")
            out["version_http"] = v.status_code
            if v.status_code != 200:
                failures.append(f"公网 HTTPS /api/version 返回 {v.status_code}")
            lo = c.post("/api/logout", headers={"X-Nexus-CSRF": csrf})
            out["logout"] = lo.status_code
            if lo.status_code != 200:
                failures.append(f"公网 HTTPS 登出返回 {lo.status_code}")
    except Exception as exc:
        failures.append(f"公网 HTTPS 检查异常: {short_error(exc)}")
        out["error"] = short_error(exc)
    return out, failures


def stream_once(c: httpx.Client, headers: dict[str, str] | None = None,
                params: dict[str, Any] | None = None, timeout: float = 12.0) -> dict[str, Any]:
    ids: list[int] = []
    events: list[Any] = []
    comments: list[str] = []
    done: str | None = None
    status = ctype = cache = xacc = None
    with c.stream("GET", "/api/events/stream", headers=headers or {}, params=params or {},
                  timeout=httpx.Timeout(timeout, connect=6.0)) as r:
        status = r.status_code
        ctype = r.headers.get("content-type", "")
        cache = r.headers.get("cache-control", "")
        xacc = r.headers.get("x-accel-buffering", "")
        if status == 200:
            for line in r.iter_lines():
                if line.startswith("id:"):
                    try:
                        ids.append(int(line.split(":", 1)[1].strip()))
                    except ValueError:
                        pass
                elif line.startswith("data:"):
                    try:
                        events.append(json.loads(line.split(":", 1)[1].strip()))
                    except Exception:
                        events.append(None)
                elif line.startswith(": replay-done"):
                    done = line.strip()
                    break
                elif line.startswith(":"):
                    comments.append(line.strip())
    return {"status": status, "content_type": ctype, "cache_control": cache,
            "x_accel_buffering": xacc, "ids": ids, "events": events,
            "comments": comments, "replay_done": done}


def validate_sse_stream(s: dict[str, Any], after: int, expected_ids: list[int],
                        label: str, failures: list[str]) -> None:
    if s["status"] != 200:
        failures.append(f"{label}: HTTP {s['status']}")
        return
    if "text/event-stream" not in (s["content_type"] or ""):
        failures.append(f"{label}: Content-Type={s['content_type']}")
    if "no-cache" not in (s["cache_control"] or ""):
        failures.append(f"{label}: Cache-Control={s['cache_control']}")
    if s["replay_done"] is None:
        failures.append(f"{label}: 未收到 : replay-done")
    ids = s["ids"]
    if ids != sorted(ids) or len(ids) != len(set(ids)):
        failures.append(f"{label}: SSE id 非单调或重复: {ids[:10]}")
    if any(i <= after for i in ids):
        failures.append(f"{label}: 回放了 <= after={after} 的事件: {ids[:10]}")
    if expected_ids and ids[:len(expected_ids)] != expected_ids:
        failures.append(f"{label}: 回放 id 与历史不一致 expected_prefix={expected_ids[:5]} got={ids[:5]}")
    for ev, eid in zip(s["events"], ids):
        if not isinstance(ev, dict) or ev.get("seq") != eid or not all(k in ev for k in ("type", "agent", "task_id", "ts")):
            failures.append(f"{label}: SSE data 帧字段异常 id={eid}")
            break


def sse_checks(c: httpx.Client, label: str, failures: list[str], warnings_: list[str]) -> dict[str, Any]:
    out: dict[str, Any] = {"label": label}
    try:
        r = c.get("/api/events/history", params={"after": 0, "limit": 1})
        if r.status_code != 200:
            failures.append(f"{label}: events/history HTTP {r.status_code}")
            return out
        hj = safe_json(r) or {}
        max_seq = int(hj.get("max_seq") or 0)
        out["max_seq"] = max_seq
        if max_seq <= 0:
            out["status"] = "pending_no_events"
            warnings_.append(f"{label}: 事件库为空，SSE 回放无法断言（标 pending）")
            # 仍验证默认流能打开并立即 replay-done
            try:
                s0 = stream_once(c)
                out["default_open"] = {"status": s0["status"], "replay_done": s0["replay_done"],
                                       "content_type": s0["content_type"]}
                if s0["status"] != 200 or s0["replay_done"] is None:
                    failures.append(f"{label}: 默认 SSE 流打开失败")
            except Exception as exc:
                failures.append(f"{label}: 默认 SSE 流异常 {short_error(exc)}")
            return out

        after = max(0, max_seq - 2)
        rh = c.get("/api/events/history", params={"after": after, "limit": 1000})
        tail = [e.get("seq") for e in ((safe_json(rh) or {}).get("events") or [])]
        out["after"] = after
        out["expected_ids"] = tail
        # 1) Last-Event-ID 请求头回放
        s1 = stream_once(c, headers={"Last-Event-ID": str(after)})
        validate_sse_stream(s1, after, tail, f"{label} Last-Event-ID", failures)
        out["last_event_id"] = {
            "status": s1["status"], "content_type": s1["content_type"],
            "cache_control": s1["cache_control"], "x_accel_buffering": s1["x_accel_buffering"],
            "ids": s1["ids"], "replay_done": s1["replay_done"],
            "events_have_valid_fields": all(
                isinstance(ev, dict) and ev.get("seq") == eid for ev, eid in zip(s1["events"], s1["ids"])
            ),
        }
        # 2) after 查询参数回放
        s2 = stream_once(c, params={"after": after})
        validate_sse_stream(s2, after, tail, f"{label} after-param", failures)
        out["after_param"] = {"status": s2["status"], "ids": s2["ids"],
                              "replay_done": s2["replay_done"]}
        # 3) 无 after 默认从当前最大序号开始（只验证能立即打开并回 replay-done）
        s3 = stream_once(c)
        default_ok = s3["status"] == 200 and s3["replay_done"] is not None and not s3["ids"]
        out["default_open"] = {"status": s3["status"], "ids": s3["ids"],
                               "replay_done": s3["replay_done"], "ok": default_ok}
        if not default_ok:
            failures.append(f"{label}: 默认 SSE 应无回放并立即 replay-done（got status={s3['status']} ids={s3['ids']}）")
        out["status"] = "pass"
    except Exception as exc:
        out["status"] = "error"
        out["error"] = short_error(exc)
        failures.append(f"{label}: SSE 检查异常 {short_error(exc)}")
    return out


def run_sse_authenticated(base: str, label: str, failures: list[str], warnings_: list[str]) -> dict[str, Any]:
    pw = read_password()
    try:
        c_connect = 15.0 if base.startswith("https://") else 8.0
        with make_client(base, timeout=35, connect=c_connect) as c:
            lr = login_with_retry(c, pw)
            if lr.status_code != 200:
                failures.append(f"{label}: SSE 登录失败 {lr.status_code}")
                return {"label": label, "status": "login_failed"}
            csrf = (safe_json(lr) or {}).get("csrf") or ""
            res = sse_checks(c, label, failures, warnings_)
            try:
                c.post("/api/logout", headers={"X-Nexus-CSRF": csrf})
            except Exception:
                pass
            return res
    except Exception as exc:
        failures.append(f"{label}: SSE 登录异常 {short_error(exc)}")
        return {"label": label, "status": "error", "error": short_error(exc)}


def version_and_release(c: httpx.Client, failures: list[str], warnings_: list[str]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    # /api/version
    r = c.get("/api/version")
    vj = safe_json(r) or {}
    out["api_version"] = {"status": r.status_code}
    req = ("latest", "current", "available", "min_ios", "notes")
    missing = [k for k in req if k not in vj]
    if r.status_code != 200 or missing:
        failures.append(f"/api/version 异常 status={r.status_code} missing={missing}")
    out["api_version"].update({k: vj.get(k) for k in ("latest", "current", "available", "min_ios", "ipa_url", "sha256")})
    out["api_version"]["source"] = vj.get("source")
    out["api_version"]["checked_at"] = vj.get("checked_at")

    # /releases/version.json（无鉴权静态）
    with make_client(QA_BASE) as u:
        rv = u.get("/releases/version.json")
        rs = u.get("/releases/source.json")
    version_json = safe_json(rv) or {}
    source_json = safe_json(rs) or {}
    out["releases_version_json"] = {
        "status": rv.status_code,
        "latest": version_json.get("latest"), "current": version_json.get("current"),
        "available": version_json.get("available"), "ipa_url": version_json.get("ipa_url"),
        "sha256": version_json.get("sha256"), "min_ios": version_json.get("min_ios"),
    }
    out["source_json"] = {"status": rs.status_code}
    if rv.status_code != 200 or not version_json:
        failures.append(f"/releases/version.json 异常 status={rv.status_code}")
    if rs.status_code != 200 or not source_json:
        failures.append(f"/releases/source.json 异常 status={rs.status_code}")
        return out

    # /api/version 与发布清单一致性（忽略 /api/version 额外字段）
    overlap = [k for k in ("latest", "current", "available", "min_ios", "ipa_url", "sha256", "published_at", "notes")
               if k in vj and k in version_json]
    mismatch = {k: {"api": vj.get(k), "manifest": version_json.get(k)} for k in overlap if vj.get(k) != version_json.get(k)}
    out["api_vs_manifest_mismatch"] = mismatch
    if mismatch:
        failures.append(f"/api/version 与 /releases/version.json 不一致: {sorted(mismatch)}")
    out["api_vs_manifest_keys_checked"] = overlap

    # source.json 结构
    name = source_json.get("name")
    apps = source_json.get("apps") or []
    app = apps[0] if apps and isinstance(apps[0], dict) else {}
    versions = app.get("versions") or []
    out["source_json"].update({
        "name": name, "identifier": source_json.get("identifier"),
        "bundle_identifier": app.get("bundleIdentifier"),
        "versions_count": len(versions),
        "versions": [v.get("version") for v in versions if isinstance(v, dict)],
    })
    if name != "天枢个人源" or source_json.get("identifier") != "com.tianshu.nexus.source" or \
            app.get("bundleIdentifier") != "com.tianshu.nexus":
        failures.append("source.json 基本字段异常（name/identifier/bundleIdentifier）")

    local_ipas = sorted(p.name for p in RELEASES.glob("*.ipa"))
    out["local_ipa_files"] = local_ipas

    # iOS 工程版本号仅作缺口提示，不修改
    ios_versions: dict[str, Any] = {}
    try:
        py = (ROOT / "ios" / "project.yml").read_text(encoding="utf-8")
        m = re.search(r'MARKETING_VERSION:\s*"([^"]+)"', py)
        if m:
            ios_versions["project_yml_marketing_version"] = m.group(1)
    except Exception:
        pass
    try:
        am = (ROOT / "ios" / "NexusCore" / "Sources" / "NexusCore" / "AppModel.swift").read_text(encoding="utf-8")
        m = re.search(r'appVersion\s*=\s*"([^"]+)"', am)
        if m:
            ios_versions["app_model_version"] = m.group(1)
    except Exception:
        pass
    out["ios_versions"] = ios_versions

    if "app_model_version" in ios_versions and "project_yml_marketing_version" in ios_versions and \
            ios_versions["app_model_version"] != ios_versions["project_yml_marketing_version"]:
        warnings_.append(
            f"iOS AppModel.appVersion={ios_versions['app_model_version']} 与 project.yml "
            f"MARKETING_VERSION={ios_versions['project_yml_marketing_version']} 不一致"
        )
    latest = version_json.get("latest")
    if latest and "project_yml_marketing_version" in ios_versions and latest != ios_versions["project_yml_marketing_version"]:
        warnings_.append(
            f"发布清单 latest={latest} 与 iOS 工程版本 {ios_versions['project_yml_marketing_version']} 不一致"
        )

    available = bool(version_json.get("available"))
    ipa_url = version_json.get("ipa_url")
    pub = {
        "status": "pending",
        "available": available,
        "latest": latest,
        "reason": "",
        "sha256": version_json.get("sha256"),
        "ipa_url": ipa_url,
        "local_ipa_files": local_ipas,
        "checks": {},
    }
    if available and ipa_url:
        pub["status"] = "published"
        url = ipa_url if str(ipa_url).startswith("http") else urljoin(PUBLIC_BASE + "/", str(ipa_url))
        expected_source = None
        for v in versions:
            if isinstance(v, dict) and v.get("version") == latest:
                expected_source = v
                break
        try:
            h = hashlib.sha256()
            total = 0
            with httpx.Client(timeout=httpx.Timeout(120.0, connect=10.0), trust_env=False,
                              follow_redirects=True) as dl:
                with dl.stream("GET", url) as resp:
                    cl = resp.headers.get("content-length")
                    status = resp.status_code
                    ctype = resp.headers.get("content-type")
                    if status == 200:
                        for chunk in resp.iter_bytes():
                            h.update(chunk)
                            total += len(chunk)
            digest = h.hexdigest()
            checks: dict[str, Any] = {
                "status": status,
                "content_type": ctype,
                "content_length_header": int(cl) if cl and cl.isdigit() else cl,
                "actual_bytes": total,
                "actual_sha256": digest,
                "expected_sha256": version_json.get("sha256"),
                "source_version_sha256": expected_source.get("sha256") if expected_source else None,
                "source_version_size": expected_source.get("size") if expected_source else None,
                "content_length_match": bool(cl and cl.isdigit() and int(cl) == total),
                "sha256_match_manifest": bool(version_json.get("sha256") and digest.lower() == str(version_json["sha256"]).lower()),
                "sha256_match_source": bool(expected_source and expected_source.get("sha256") and
                                             digest.lower() == str(expected_source["sha256"]).lower()),
                "size_match_source": bool(expected_source and expected_source.get("size") is not None and
                                          int(expected_source["size"]) == total),
            }
            pub["checks"] = checks
            if status != 200:
                failures.append(f"IPA 下载返回 {status}")
            if not checks["content_length_match"]:
                failures.append(f"IPA Content-Length 不匹配: header={cl} actual={total}")
            if not checks["sha256_match_manifest"]:
                failures.append("IPA SHA-256 与 version.json 不一致")
            if expected_source and not checks["sha256_match_source"]:
                failures.append("IPA SHA-256 与 source.json 不一致")
            if expected_source and not checks["size_match_source"]:
                failures.append("IPA 大小与 source.json size 不一致")
            if expected_source and expected_source.get("version") != latest:
                failures.append("source.json 最新版本与 version.json latest 不一致")
        except Exception as exc:
            pub["status"] = "error"
            pub["reason"] = short_error(exc)
            failures.append(f"IPA 校验异常: {short_error(exc)}")
    else:
        pub["reason"] = "version.json available=false / ipa_url=null，发布源 versions 为空；IPA 尚未发布"
        if versions:
            warnings_.append("source.json 存在历史 versions 但当前 available=false（可能已回滚或下架）")
        if local_ipas:
            warnings_.append(f"releases 目录存在 IPA 文件但未发布到 source.json: {local_ipas}")
    out["ipa"] = pub
    return out


def endpoints_check(c: httpx.Client, failures: list[str]) -> dict[str, Any]:
    out: dict[str, Any] = {"auth_required": {}, "public": {}}
    specs = [
        ("/api/version", ["latest", "current", "available"]),
        ("/api/events/history?limit=5", ["events", "max_seq"]),
        ("/api/agents", ["agents"]),
        ("/api/tasks", ["active", "scheduled"]),
        ("/api/devices", ["devices"]),
        ("/api/projects", ["projects"]),
        ("/api/ops", ["host", "usage"]),
        ("/api/aiops", []),
        ("/api/certificates", []),
        ("/api/voice", []),
        ("/api/notifications", ["items", "unread"]),
        ("/api/me", ["authenticated"]),
        ("/api/security/status", ["elevated_remaining"]),
    ]
    for path, keys in specs:
        t0 = time.perf_counter()
        try:
            r = c.get(path, timeout=30)
            j = safe_json(r)
            info = {"status": r.status_code, "elapsed_s": elapsed(t0)}
            if keys:
                miss = [k for k in keys if not isinstance(j, dict) or k not in j]
                info["missing_keys"] = miss
                if miss:
                    failures.append(f"{path} 缺少字段 {miss}")
            if r.status_code != 200:
                failures.append(f"{path} 返回 {r.status_code}")
            out["auth_required"][path] = info
        except Exception as exc:
            out["auth_required"][path] = {"error": short_error(exc)}
            failures.append(f"{path} 异常: {short_error(exc)}")
    with make_client(QA_BASE) as u:
        for path in ["/", "/manifest.webmanifest", "/sw.js", "/static/app.js",
                     "/healthz", "/releases/source.json", "/releases/version.json"]:
            try:
                r = u.get(path, timeout=15)
                out["public"][path] = {"status": r.status_code, "bytes": len(r.content)}
                if r.status_code != 200:
                    failures.append(f"公开静态 {path} 返回 {r.status_code}")
            except Exception as exc:
                out["public"][path] = {"error": short_error(exc)}
                failures.append(f"公开静态 {path} 异常: {short_error(exc)}")
    return out


NEEDLES = ["API_SERVER_KEY=", "x-mobile-token", "auth-token", "BEGIN OPENSSH PRIVATE KEY",
           "BEGIN RSA PRIVATE KEY", "nexus_pass"]


def static_security(secrets: dict[str, str]) -> tuple[dict[str, Any], list[str]]:
    out: dict[str, Any] = {"served_assets": {}, "local_files_scanned": 0, "secret_candidates_count": len(secrets),
                           "leaks": []}
    failures: list[str] = []
    paths = ["/", "/static/app.js", "/static/styles.css", "/static/index.html",
             "/manifest.webmanifest", "/sw.js", "/releases/source.json", "/releases/version.json"]

    def scan(name: str, data: bytes) -> None:
        for sname, val in secrets.items():
            if val and val.encode("utf-8") in data:
                out["leaks"].append({"asset": name, "kind": "secret_value", "name": sname})
                failures.append(f"静态资产 {name} 泄露密钥值 {sname}")
        for needle in NEEDLES:
            if needle.encode("utf-8") in data:
                out["leaks"].append({"asset": name, "kind": "needle", "name": needle})
                failures.append(f"静态资产 {name} 命中敏感串 {needle}")

    try:
        with make_client(PUBLIC_BASE, timeout=20) as c:
            for path in paths:
                r = c.get(path)
                out["served_assets"][path] = {"status": r.status_code, "bytes": len(r.content)}
                if r.status_code != 200:
                    failures.append(f"静态资产 {path} 返回 {r.status_code}")
                scan("served:" + path, r.content)
    except Exception as exc:
        failures.append(f"公网静态资产扫描异常: {short_error(exc)}")
        out["error"] = short_error(exc)

    local_files: list[Path] = []
    if STATIC_SRC.exists():
        local_files.extend(sorted(p for p in STATIC_SRC.rglob("*") if p.is_file()))
    local_files.extend(sorted(p for p in RELEASES.glob("*.json") if p.is_file()))
    for p in local_files:
        try:
            out["local_files_scanned"] += 1
            scan("local:" + str(p.relative_to(ROOT)), p.read_bytes())
        except Exception as exc:
            failures.append(f"本地静态文件读取失败 {p.name}: {short_error(exc)}")
    out["leaks"] = sorted({(x["asset"], x["kind"], x["name"]) for x in out["leaks"]})
    out["leaks"] = [{"asset": a, "kind": k, "name": n} for a, k, n in out["leaks"]]
    return out, failures


# ---------------------------------------------------------------------------
# 进程 PID 与 TLS
# ---------------------------------------------------------------------------

def collect_pids() -> dict[str, list[int]]:
    found = {"hermes_gateway": [], "dsh_web": [], "nexus_3095": []}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            raw = Path(f"/proc/{entry}/cmdline").read_bytes()
        except Exception:
            continue
        cmd = raw.replace(b"\x00", b" ").decode("utf-8", "ignore").strip()
        if not cmd:
            continue
        try:
            exe = os.path.basename(os.readlink(f"/proc/{entry}/exe")).lower()
        except Exception:
            exe = ""
        if "hermes_cli.main" in cmd and "gateway run" in cmd:
            found["hermes_gateway"].append(int(entry))
        if "dsh web --host" in cmd and "node" in exe:
            found["dsh_web"].append(int(entry))
        if "-m uvicorn" in cmd and "server:app" in cmd and "--port 3095" in cmd and "python" in exe:
            found["nexus_3095"].append(int(entry))
    for k in found:
        found[k] = sorted(found[k])
    return found


def tls_cert_info(host: str, port: int = 443) -> dict[str, Any]:
    """用 openssl 读取证书 subject/issuer/dates；不校验证书（用于确认固定证书未被替换）。"""
    try:
        p1 = subprocess.run(
            ["openssl", "s_client", "-connect", f"{host}:{port}", "-servername", host],
            input=b"", stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10,
        )
        p2 = subprocess.run(
            ["openssl", "x509", "-noout", "-subject", "-issuer", "-dates"],
            input=p1.stdout, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=8,
        )
        text = p2.stdout.decode("utf-8", "ignore")
        info: dict[str, Any] = {"raw": " | ".join(x.strip() for x in text.splitlines() if x.strip())}
        for line in text.splitlines():
            if line.startswith("subject="):
                info["subject"] = line.split("=", 1)[1].strip()
            elif line.startswith("issuer="):
                info["issuer"] = line.split("=", 1)[1].strip()
            elif line.startswith("notBefore="):
                info["not_before"] = line.split("=", 1)[1].strip()
            elif line.startswith("notAfter="):
                info["not_after"] = line.split("=", 1)[1].strip()
        return info
    except Exception as exc:
        return {"error": short_error(exc)}


def http_probe(url: str, *, verify: bool = True, timeout: float = 10.0,
               follow_redirects: bool = False) -> dict[str, Any]:
    t0 = time.perf_counter()
    try:
        with httpx.Client(timeout=httpx.Timeout(timeout, connect=6.0), trust_env=False,
                          verify=verify, follow_redirects=follow_redirects) as c:
            r = c.get(url)
            return {"status": r.status_code, "elapsed_s": elapsed(t0),
                    "location": r.headers.get("location"),
                    "content_type": r.headers.get("content-type"),
                    "server": r.headers.get("server")}
    except Exception as exc:
        return {"error": short_error(exc), "elapsed_s": elapsed(t0)}


# ---------------------------------------------------------------------------
# 生产隔离：临时副本 3096 故障注入 + 生产网络/PID 回归
# ---------------------------------------------------------------------------

def isolation_checks(secrets: dict[str, str]) -> dict[str, Any]:
    iso: dict[str, Any] = {
        "pids_before": collect_pids(),
        "production_secret_mtime_before": None,
        "production_health_before": http_probe(QA_BASE + "/healthz"),
        "fault_injection": {},
        "temp_security": {},
        "production_after": {},
        "temp_lifecycle": {},
        "network_regression": {},
        "static_security": {},
    }
    faults: list[str] = []
    qa_failures: list[str] = []
    qa_warnings: list[str] = []
    try:
        iso["production_secret_mtime_before"] = PROD_SECRET.stat().st_mtime_ns
    except Exception:
        pass

    pw = read_password()
    temp_root = Path(tempfile.mkdtemp(prefix="nexus-qa-v031-"))
    temp_log = temp_root / "uvicorn.log"
    proc: subprocess.Popen | None = None
    try:
        shutil.copy2(PROD_SERVER, temp_root / "server.py")
        shutil.copytree(STATIC_SRC, temp_root / "static")
        state_dir = temp_root / "state"
        env = os.environ.copy()
        env.update({
            "NEXUS_DSH_BASE": DEAD_DSH,
            "NEXUS_HERMES_BASE": os.environ.get("NEXUS_HERMES_BASE", "http://127.0.0.1:8642"),
            "NEXUS_STATE_DIR": str(state_dir),
            "NEXUS_PASS_FILE": str(PASS_FILE),
            "PYTHONUNBUFFERED": "1",
        })
        cmd = [sys.executable, "-m", "uvicorn", "server:app", "--host", "127.0.0.1",
               "--port", str(ISOLATION_PORT)]
        iso["fault_injection"]["command"] = " ".join(cmd)
        iso["fault_injection"]["cwd"] = str(temp_root)
        iso["fault_injection"]["env_overrides"] = {
            "NEXUS_DSH_BASE": DEAD_DSH,
            "NEXUS_HERMES_BASE": env["NEXUS_HERMES_BASE"],
            "NEXUS_STATE_DIR": str(state_dir),
            "NEXUS_PASS_FILE": str(PASS_FILE),
        }
        iso["fault_injection"]["copied_from"] = str(PROD_SERVER)
        iso["fault_injection"]["port"] = ISOLATION_PORT

        with open(temp_log, "wb") as lf:
            proc = subprocess.Popen(cmd, cwd=str(temp_root), env=env, stdout=lf,
                                    stderr=subprocess.STDOUT, start_new_session=True)
        tbase = f"http://127.0.0.1:{ISOLATION_PORT}"
        started = False
        deadline = time.time() + 25
        while time.time() < deadline:
            if proc.poll() is not None:
                break
            try:
                with httpx.Client(timeout=2.0, trust_env=False) as hc:
                    if hc.get(tbase + "/healthz").status_code == 200:
                        started = True
                        break
            except Exception:
                pass
            time.sleep(0.25)
        iso["temp_lifecycle"]["started"] = started
        iso["temp_lifecycle"]["pid"] = proc.pid
        if not started:
            tail = ""
            try:
                tail = temp_log.read_text(encoding="utf-8", errors="replace")[-1200:]
            except Exception:
                pass
            faults.append("临时隔离实例 3096 启动失败")
            iso["temp_lifecycle"]["log_tail"] = tail
            raise RuntimeError("temp instance failed to start")

        # 故障注入：DSH 指向死端口
        with make_client(tbase, timeout=35) as tc:
            lr = tc.post("/api/login", json={"password": pw})
            fault: dict[str, Any] = {"temp_healthz": http_probe(tbase + "/healthz")["status"],
                                     "login": lr.status_code}
            if lr.status_code != 200:
                faults.append(f"隔离实例登录失败 {lr.status_code}")
            # /api/agents
            t0 = time.perf_counter()
            ra = tc.get("/api/agents", timeout=35)
            ag = {a.get("id"): a for a in ((safe_json(ra) or {}).get("agents") or []) if isinstance(a, dict)}
            fault["agents_http"] = ra.status_code
            fault["agents_elapsed_s"] = elapsed(t0)
            fault["agents"] = {k: {"status": v.get("status"), "detail": v.get("detail")}
                               for k, v in ag.items()}
            # /api/tasks
            t0 = time.perf_counter()
            rt = tc.get("/api/tasks", timeout=35)
            tj = safe_json(rt) or {}
            fault["tasks_http"] = rt.status_code
            fault["tasks_elapsed_s"] = elapsed(t0)
            fault["tasks_errors"] = {k: v for k, v in (tj.get("errors") or {}).items() if v}
            fault["tasks_active"] = len(tj.get("active") or [])
            fault["tasks_scheduled"] = len(tj.get("scheduled") or [])
            # /api/projects /api/devices /api/ops
            t0 = time.perf_counter()
            rp = tc.get("/api/projects", timeout=35)
            fault["projects_http"] = rp.status_code
            fault["projects_elapsed_s"] = elapsed(t0)
            fault["projects_count"] = len((safe_json(rp) or {}).get("projects") or [])
            t0 = time.perf_counter()
            rd = tc.get("/api/devices", timeout=40)
            dj = safe_json(rd) or {}
            fault["devices_http"] = rd.status_code
            fault["devices_elapsed_s"] = elapsed(t0)
            fault["devices"] = {d.get("id"): {"status": d.get("status"), "online": d.get("online")}
                                for d in (dj.get("devices") or []) if isinstance(d, dict)}
            r_o = tc.get("/api/ops", timeout=40)
            oj = safe_json(r_o) or {}
            fault["ops_http"] = r_o.status_code
            fault["ops_hermes_status"] = next(
                (a.get("status") for a in (oj.get("agents") or []) if a.get("id") == "hermes"), None)
            fault["ops_dsh_status"] = next(
                (a.get("status") for a in (oj.get("agents") or []) if a.get("id") == "dsh"), None)

        hermes_status = ((fault["agents"].get("hermes") or {}).get("status"))
        dsh_status = ((fault["agents"].get("dsh") or {}).get("status"))
        if fault["agents_http"] != 200:
            faults.append(f"隔离实例 /api/agents 返回 {fault['agents_http']}")
        if hermes_status != "online":
            faults.append(f"隔离实例 Hermes 应为 online，实际 {hermes_status}")
        if dsh_status != "offline":
            faults.append(f"隔离实例 DSH 应为 offline，实际 {dsh_status}")
        if fault["tasks_http"] != 200 or fault["projects_http"] != 200 or fault["devices_http"] != 200:
            faults.append("隔离实例 tasks/projects/devices 存在非 200")
        if "dsh" not in fault["tasks_errors"]:
            faults.append("隔离实例 /api/tasks 未报告 DSH 错误")
        if any(k != "dsh" for k in fault["tasks_errors"]):
            faults.append(f"隔离实例非 DSH 错误: {sorted(fault['tasks_errors'])}")
        fault["checks"] = {
            "hermes_online": hermes_status == "online",
            "dsh_offline": dsh_status == "offline",
            "tasks_projects_devices_200": fault["tasks_http"] == 200 and fault["projects_http"] == 200 and fault["devices_http"] == 200,
            "only_dsh_error": "dsh" in fault["tasks_errors"] and all(k == "dsh" for k in fault["tasks_errors"]),
        }
        iso["fault_injection"].update(fault)

        # ---- 临时实例上的失败锁定（合成 XFF，避免锁死自己）----
        lockout: dict[str, Any] = {}
        try:
            statuses = []
            with make_client(tbase, timeout=15) as badc:
                for _ in range(5):
                    r = badc.post("/api/login", headers={"X-Forwarded-For": "203.0.113.10"},
                                  json={"password": "wrong-lockout-test"})
                    statuses.append(r.status_code)
                r6 = badc.post("/api/login", headers={"X-Forwarded-For": "203.0.113.10"},
                               json={"password": "wrong-lockout-test"})
                statuses.append(r6.status_code)
                r6j = safe_json(r6) or {}
                rgood_locked = badc.post("/api/login", headers={"X-Forwarded-For": "203.0.113.10"},
                                         json={"password": pw})
                other_ip = badc.post("/api/login", headers={"X-Forwarded-For": "203.0.113.11"},
                                     json={"password": pw})
                normal_login = badc.post("/api/login", json={"password": pw})
            lockout["login"] = {
                "bad_statuses": statuses,
                "retry_after": r6j.get("retry_after"),
                "good_while_locked": rgood_locked.status_code,
                "other_ip_login": other_ip.status_code,
                "normal_ip_login": normal_login.status_code,
            }
            if statuses[:5] != [401] * 5 or statuses[5] != 429:
                qa_failures.append(f"登录失败锁定序列异常: {statuses}")
            if rgood_locked.status_code != 429:
                qa_failures.append("锁定期间正确口令仍应 429")
            if other_ip.status_code != 200:
                qa_failures.append(f"锁定应按 IP 隔离，其他 IP 登录返回 {other_ip.status_code}")
            if normal_login.status_code != 200:
                qa_failures.append(f"回环 IP 被误锁，正常登录返回 {normal_login.status_code}")
        except Exception as exc:
            qa_failures.append(f"登录失败锁定测试异常: {short_error(exc)}")
            lockout["error"] = short_error(exc)

        # ---- 临时实例上的解锁失败锁定 ----
        try:
            with make_client(tbase, timeout=15) as uc:
                xip = {"X-Forwarded-For": "203.0.113.20"}
                lu = uc.post("/api/login", headers=xip, json={"password": pw})
                ucsrf = (safe_json(lu) or {}).get("csrf") or ""
                ust = []
                for _ in range(5):
                    r = uc.post("/api/security/unlock", headers={**xip, "X-Nexus-CSRF": ucsrf},
                                json={"password": "wrong-unlock-test"})
                    ust.append(r.status_code)
                r6 = uc.post("/api/security/unlock", headers={**xip, "X-Nexus-CSRF": ucsrf},
                             json={"password": "wrong-unlock-test"})
                ust.append(r6.status_code)
                rgood = uc.post("/api/security/unlock", headers={**xip, "X-Nexus-CSRF": ucsrf},
                                json={"password": pw})
            with make_client(tbase, timeout=15) as nc:
                ln = nc.post("/api/login", json={"password": pw})
                ncsrf = (safe_json(ln) or {}).get("csrf") or ""
                nok = nc.post("/api/security/unlock", headers={"X-Nexus-CSRF": ncsrf},
                              json={"password": pw})
            lockout["unlock"] = {
                "bad_statuses": ust, "good_while_locked": rgood.status_code,
                "other_ip_unlock": nok.status_code,
            }
            if ust[:5] != [401] * 5 or ust[5] != 429:
                qa_failures.append(f"解锁失败锁定序列异常: {ust}")
            if rgood.status_code != 429:
                qa_failures.append("解锁锁定期间正确口令仍应 429")
            if nok.status_code != 200:
                qa_failures.append(f"其他 IP 解锁不受影响应为 200，实际 {nok.status_code}")
        except Exception as exc:
            qa_failures.append(f"解锁失败锁定测试异常: {short_error(exc)}")
            lockout["unlock_error"] = short_error(exc)
        iso["temp_security"]["lockout"] = lockout

        # ---- 临时实例上的会话撤销（不碰生产会话）----
        revocation: dict[str, Any] = {}
        try:
            # 生产会话监视器：验证临时实例 revoke 不影响生产
            with make_client(QA_BASE, timeout=20) as pm:
                pl = pm.post("/api/login", json={"password": pw})
                pm_csrf = (safe_json(pl) or {}).get("csrf") or ""
                revocation["production_monitor_login"] = pl.status_code
                revocation["production_monitor_before_temp_revoke"] = pm.get("/api/agents").status_code

                with make_client(tbase, timeout=20) as ta, make_client(tbase, timeout=20) as tb:
                    la = ta.post("/api/login", json={"password": pw})
                    lb = tb.post("/api/login", json={"password": pw})
                    ca = (safe_json(la) or {}).get("csrf") or ""
                    old_cookie_a = ta.cookies.get("nexus_session") or ""
                    old_cookie_b = tb.cookies.get("nexus_session") or ""
                    revocation["temp_login_a"] = la.status_code
                    revocation["temp_login_b"] = lb.status_code
                    revocation["temp_both_valid_before"] = {
                        "a": ta.get("/api/agents").status_code,
                        "b": tb.get("/api/agents").status_code,
                    }
                    r_nocsrf = ta.post("/api/security/revoke-all", json={"password": pw})
                    r_wrongpw = ta.post("/api/security/revoke-all", headers={"X-Nexus-CSRF": ca},
                                        json={"password": "wrong-revoke-test"})
                    revocation["temp_revoke_missing_csrf"] = r_nocsrf.status_code
                    revocation["temp_revoke_wrong_password"] = r_wrongpw.status_code
                    revocation["temp_still_valid_after_failed_revoke"] = ta.get("/api/agents").status_code
                    r_ok = ta.post("/api/security/revoke-all", headers={"X-Nexus-CSRF": ca},
                                   json={"password": pw})
                    revocation["temp_revoke_ok"] = r_ok.status_code
                    # A 的 cookie 被响应对端删除，用旧值重放验证签名密钥已轮换
                    with make_client(tbase, timeout=15) as replay_a:
                        replay_a.cookies.set("nexus_session", old_cookie_a)
                        revocation["temp_old_cookie_a_after_revoke"] = replay_a.get("/api/agents").status_code
                    with make_client(tbase, timeout=15) as replay_b:
                        replay_b.cookies.set("nexus_session", old_cookie_b)
                        revocation["temp_old_cookie_b_after_revoke"] = replay_b.get("/api/agents").status_code
                    with make_client(tbase, timeout=15) as fresh:
                        fl = fresh.post("/api/login", json={"password": pw})
                        revocation["temp_fresh_login_after_revoke"] = fl.status_code
                        revocation["temp_fresh_valid"] = fresh.get("/api/agents").status_code
                # 临时 revoke 后生产仍有效
                revocation["production_monitor_after_temp_revoke"] = pm.get("/api/agents").status_code
                revocation["production_agents_status_after_temp"] = {
                    a.get("id"): a.get("status")
                    for a in ((safe_json(pm.get("/api/agents")) or {}).get("agents") or [])
                    if isinstance(a, dict)
                }
                pm.post("/api/logout", headers={"X-Nexus-CSRF": pm_csrf})

            checks = [
                (revocation["temp_both_valid_before"]["a"] == 200 and revocation["temp_both_valid_before"]["b"] == 200,
                 "临时实例双会话初始应有效"),
                (revocation["temp_revoke_missing_csrf"] == 403, "revoke 缺 CSRF 应 403"),
                (revocation["temp_revoke_wrong_password"] == 401, "revoke 错口令应 401"),
                (revocation["temp_still_valid_after_failed_revoke"] == 200, "失败 revoke 不应破坏会话"),
                (revocation["temp_revoke_ok"] == 200, "revoke 正确口令应 200"),
                (revocation["temp_old_cookie_a_after_revoke"] == 401, "revoke 后旧 Cookie A 应 401"),
                (revocation["temp_old_cookie_b_after_revoke"] == 401, "revoke 后旧 Cookie B 应 401"),
                (revocation["temp_fresh_login_after_revoke"] == 200 and revocation["temp_fresh_valid"] == 200,
                 "revoke 后新登录应有效"),
                (revocation["production_monitor_login"] == 200 and revocation["production_monitor_before_temp_revoke"] == 200
                 and revocation["production_monitor_after_temp_revoke"] == 200,
                 "临时 revoke 不得影响生产会话"),
            ]
            for ok, msg in checks:
                if not ok:
                    qa_failures.append("会话撤销: " + msg)
            revocation["checks"] = {msg: ok for ok, msg in checks}
        except Exception as exc:
            qa_failures.append(f"会话撤销测试异常: {short_error(exc)}")
            revocation["error"] = short_error(exc)
        iso["temp_security"]["session_revocation"] = revocation

        # ---- 生产隔离回归：PID / 密钥文件 / 3095 未被影响 ----
        iso["production_after"]["nexus_3095_health"] = http_probe(QA_BASE + "/healthz")
        iso["production_after"]["secret_mtime_ns"] = None
        try:
            iso["production_after"]["secret_mtime_ns"] = PROD_SECRET.stat().st_mtime_ns
        except Exception:
            pass
        iso["production_after"]["secret_mtime_unchanged"] = (
            iso["production_after"]["secret_mtime_ns"] == iso["production_secret_mtime_before"]
        )
        if not iso["production_after"]["secret_mtime_unchanged"]:
            faults.append("生产 .state/secret mtime 变化（临时 revoke 可能未隔离）")
        if (iso["production_after"]["nexus_3095_health"].get("status") != 200):
            faults.append("故障注入期间/之后 3095 healthz 非 200")
    finally:
        # 清理临时实例
        if proc is not None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except Exception:
                pass
            try:
                proc.wait(timeout=6)
            except Exception:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except Exception:
                    pass
                try:
                    proc.wait(timeout=3)
                except Exception:
                    pass
            iso["temp_lifecycle"]["exit_code"] = proc.poll()
        # 确认 3096 已关闭
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
                s.settimeout(1.0)
                iso["temp_lifecycle"]["port_closed_after"] = s.connect_ex(("127.0.0.1", ISOLATION_PORT)) != 0
        except Exception:
            iso["temp_lifecycle"]["port_closed_after"] = None
        if iso["temp_lifecycle"].get("port_closed_after") is False:
            faults.append(f"临时端口 {ISOLATION_PORT} 清理后仍可连接")
        try:
            shutil.rmtree(temp_root, ignore_errors=True)
        except Exception:
            pass
        iso["temp_lifecycle"]["temp_dir_removed"] = not temp_root.exists()

    # 网络/既有服务回归
    net: dict[str, Any] = {}
    net["http_80_nexus"] = http_probe(f"http://{PUBLIC_HOST}/nexus/")
    r80 = net["http_80_nexus"]
    if r80.get("status") != 308 or r80.get("location") != "https://120.53.91.20:8082/nexus/":
        faults.append(f"80 /nexus/ 跳转异常: {r80}")
    net["https_8082_cert"] = tls_cert_info(PUBLIC_HOST, 8082)
    net["https_8082_healthz"] = http_probe(f"https://{PUBLIC_HOST}:8082/nexus/healthz", verify=True)
    h82 = net["https_8082_healthz"]
    if h82.get("status") != 200:
        faults.append(f"8082 HTTPS healthz 异常: {h82}")
    net["https_8082_cert_issuer_ok"] = "Let's Encrypt" in (net["https_8082_cert"].get("issuer") or "")
    if not net["https_8082_cert_issuer_ok"]:
        faults.append(f"8082 证书 issuer 异常: {net['https_8082_cert']}")
    net["tls_443_c152_cert"] = tls_cert_info(PUBLIC_HOST, 443)
    c443 = net["tls_443_c152_cert"]
    net["tls_443_c152_issuer_ok"] = "C152 WSS Device Trust Root" in (c443.get("issuer") or "")
    if not net["tls_443_c152_issuer_ok"]:
        faults.append(f"443 C152 证书 issuer 异常: {c443}")
    net["public_443_healthz"] = http_probe(f"https://{PUBLIC_HOST}:443/healthz", verify=False)
    p443 = net["public_443_healthz"]
    p443_body = {}
    try:
        with httpx.Client(timeout=8, trust_env=False, verify=False) as c:
            p443_body = c.get(f"https://{PUBLIC_HOST}:443/healthz").json()
    except Exception:
        pass
    net["public_443_healthz"]["body"] = {k: p443_body.get(k) for k in ("status", "service")}
    if p443.get("status") != 200 or p443_body.get("service") != "c152-bridge":
        faults.append(f"443 C152 healthz 异常: {p443} {p443_body.get('service')}")
    net["mitv_internal_443_cert"] = tls_cert_info("172.17.0.1", 443)
    cint = net["mitv_internal_443_cert"]
    net["mitv_internal_443_issuer_ok"] = "C152 WSS Device Trust Root" in (cint.get("issuer") or "")
    if not net["mitv_internal_443_issuer_ok"]:
        faults.append(f"MiTV 内部 443 证书 issuer 异常: {cint}")
    net["mitv_internal_443_healthz"] = http_probe("https://172.17.0.1/healthz", verify=False)
    mint = net["mitv_internal_443_healthz"]
    mint_body = {}
    try:
        with httpx.Client(timeout=8, trust_env=False, verify=False) as c:
            mint_body = c.get("https://172.17.0.1/healthz").json()
    except Exception:
        pass
    net["mitv_internal_443_healthz"]["body"] = {k: mint_body.get(k) for k in ("status", "service")}
    if mint.get("status") != 200 or mint_body.get("service") != "c152-bridge":
        faults.append(f"MiTV 内部 443 异常: {mint} {mint_body.get('service')}")

    service_urls = {
        "main_80": f"http://{PUBLIC_HOST}/",
        "nexus_8082_https": f"https://{PUBLIC_HOST}:8082/nexus/",
        "plain_8082": f"http://{PUBLIC_HOST}:8082/",
        "host_8081": "http://172.17.0.1:8081/",
        "port_8083": f"http://{PUBLIC_HOST}:8083/",
        "protected_dsh": f"http://{PUBLIC_HOST}/dsh/",
        "protected_hermes": f"http://{PUBLIC_HOST}/hermes/",
        "protected_wb": f"http://{PUBLIC_HOST}/wb/",
    }
    svc: dict[str, Any] = {}
    for name, url in service_urls.items():
        p = http_probe(url, verify=True, timeout=10)
        svc[name] = p
        expected = 401 if name.startswith("protected_") else 200
        if p.get("status") != expected:
            faults.append(f"既有服务 {name} ({url}) 返回 {p.get('status') or p.get('error')}，预期 {expected}")
    net["existing_services"] = svc
    iso["network_regression"] = net

    # 静态资产密钥泄漏
    st, st_fail = static_security(secrets)
    iso["static_security"] = st

    # PIDs after
    iso["pids_after"] = collect_pids()
    before, after = iso["pids_before"], iso["pids_after"]
    pids_info = {}
    for k in ("hermes_gateway", "dsh_web", "nexus_3095"):
        unchanged = bool(before.get(k)) and before.get(k) == after.get(k)
        pids_info[k] = {"before": before.get(k), "after": after.get(k), "unchanged": unchanged}
        if not unchanged:
            faults.append(f"{k} PID 变化或缺失: before={before.get(k)} after={after.get(k)}")
    iso["pids"] = pids_info
    iso["pid_unchanged"] = all(v["unchanged"] for v in pids_info.values())

    iso["failures"] = faults + st_fail
    iso["qa_failures"] = qa_failures
    iso["qa_warnings"] = qa_warnings
    iso["pass"] = len(iso["failures"]) == 0
    return iso


def main() -> int:
    started = now_iso()
    RESULTS.mkdir(parents=True, exist_ok=True)
    secrets = read_secret_candidates()
    qa_failures: list[str] = []
    qa_warnings: list[str] = []

    prod, pf, pwarn = production_qa(secrets)
    qa_failures.extend(pf)
    qa_warnings.extend(pwarn)

    pub, pubf = public_https_qa()
    qa_failures.extend(pubf)

    sse_local = run_sse_authenticated(QA_BASE, "local_3095", qa_failures, qa_warnings)
    sse_public = run_sse_authenticated(PUBLIC_BASE, "public_https_8082", qa_failures, qa_warnings)

    # 版本/发布源/新端点需要已登录会话
    version_release: dict[str, Any] = {}
    endpoints: dict[str, Any] = {}
    with make_client(QA_BASE) as c:
        lr = c.post("/api/login", json={"password": read_password()})
        if lr.status_code != 200:
            qa_failures.append(f"版本/端点检查登录失败 {lr.status_code}")
        else:
            csrf = (safe_json(lr) or {}).get("csrf") or ""
            version_release = version_and_release(c, qa_failures, qa_warnings)
            endpoints = endpoints_check(c, qa_failures)
            try:
                c.post("/api/logout", headers={"X-Nexus-CSRF": csrf})
            except Exception:
                pass

    static_sec, static_fail = static_security(secrets)

    iso = isolation_checks(secrets)
    qa_failures.extend(iso.get("qa_failures") or [])
    qa_warnings.extend(iso.get("qa_warnings") or [])

    qa = {
        "meta": meta(started),
        "pass": len(qa_failures) == 0,
        "failures": qa_failures,
        "warnings": sorted(set(qa_warnings)),
        "auth": prod,
        "public_https": pub,
        "csrf": prod.get("csrf"),
        "lockout": (iso.get("temp_security") or {}).get("lockout"),
        "session_revocation": (iso.get("temp_security") or {}).get("session_revocation"),
        "sse": {"local_3095": sse_local, "public_https_8082": sse_public},
        "version_release": version_release,
        "endpoints": endpoints,
        "static_security": static_sec,
        "isolation_ref": "results/isolation_v031.json",
    }
    qa["meta"]["finished_at"] = now_iso()

    iso_doc = {
        "meta": qa["meta"],
        "pass": iso["pass"],
        "failures": iso["failures"],
        "fault_injection": iso["fault_injection"],
        "temp_security": iso["temp_security"],
        "temp_lifecycle": iso["temp_lifecycle"],
        "production_after": iso["production_after"],
        "pids_before": iso["pids_before"],
        "pids_after": iso["pids_after"],
        "pids": iso.get("pids"),
        "pid_unchanged": iso.get("pid_unchanged"),
        "production_secret_mtime_before": iso.get("production_secret_mtime_before"),
        "network_regression": iso.get("network_regression"),
        "static_security": iso.get("static_security"),
        "qa_ref": "results/qa_v031.json",
    }
    qa_path = RESULTS / "qa_v031.json"
    iso_path = RESULTS / "isolation_v031.json"
    qa_path.write_text(json.dumps(qa, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    iso_path.write_text(json.dumps(iso_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    summary = {
        "qa_pass": qa["pass"],
        "qa_failures": qa_failures,
        "qa_warnings": qa["warnings"],
        "isolation_pass": iso_doc["pass"],
        "isolation_failures": iso_doc["failures"],
        "qa_output": str(qa_path),
        "isolation_output": str(iso_path),
        "pids": iso.get("pids"),
    }
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    return 0 if qa["pass"] and iso_doc["pass"] else 1


if __name__ == "__main__":
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        sys.exit(main())
