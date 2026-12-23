#!/usr/bin/env python3
"""天枢 Nexus v0.2 非破坏性验收：HTTPS、鉴权、CSRF、设备、工程、太医、证书、密钥泄漏、隔离。不发模型消息。"""
import json, os, sys, time
import httpx

BASE = os.environ.get("NEXUS_BASE", "https://120.53.91.20:8082/nexus").rstrip("/")
PW = open("/opt/data/.nexus_pass").read().strip()
EXPECT_DSH = os.environ.get("NEXUS_EXPECT_DSH", "online")
EXPECT_HERMES = os.environ.get("NEXUS_EXPECT_HERMES", "online")
EXPECT_ZERO = os.environ.get("NEXUS_EXPECT_ZERO", "online")
res = {}

def c(): return httpx.Client(base_url=BASE, timeout=httpx.Timeout(30, connect=8), trust_env=False)

with c() as cli:
    # 明文 HTTP 入口必须跳转 HTTPS，不得接受登录
    try:
        plain = httpx.Client(timeout=8, trust_env=False)
        rp = plain.get("http://120.53.91.20/nexus/", follow_redirects=False)
        res["http_redirect"] = {"status": rp.status_code, "location": rp.headers.get("location", "")}
    except Exception as e:
        res["http_redirect"] = {"error": str(e)[:80]}
    res["noauth_agents"] = cli.get("/api/agents").status_code
    res["bad_password"] = cli.post("/api/login", json={"password": "definitely-wrong"}).status_code
    res["forged_cookie"] = cli.get("/api/agents", cookies={"nexus_session": "9999999999.deadbeef"}).status_code
    r = cli.post("/api/login", json={"password": PW})
    res["login"] = r.status_code
    data = r.json() if r.status_code == 200 else {}
    csrf = data.get("csrf", "")
    res["csrf_issued"] = bool(csrf)
    sc = r.headers.get("set-cookie", "")
    res["cookie_flags"] = {k: (k.lower() in sc.lower()) for k in ["httponly", "samesite=strict", "path=/", "secure"]}
    res["csrf_reject"] = cli.post("/api/security/unlock", json={"password": PW}).status_code
    hdr = {"X-Nexus-CSRF": csrf}
    res["security_headers"] = {h: bool(cli.get("/healthz").headers.get(h)) for h in ["x-content-type-options", "referrer-policy", "x-frame-options", "content-security-policy", "permissions-policy"]}

    def timed(path, **kw):
        t0 = time.time(); r = cli.get(path, **kw); dt = round(time.time() - t0, 3); return r, dt
    r, dt = timed("/api/agents"); res["agents_http"], res["agents_s"] = r.status_code, dt
    ag = {a["id"]: a for a in r.json().get("agents", [])}
    res["hermes_status"] = ag.get("hermes", {}).get("status"); res["dsh_status"] = ag.get("dsh", {}).get("status")
    res["codex_status"] = ag.get("codex", {}).get("status"); res["ops_status"] = ag.get("ops", {}).get("status")
    r, dt = timed("/api/tasks"); res["tasks_http"], res["tasks_s"] = r.status_code, dt; tj = r.json()
    res["tasks_active"] = len(tj.get("active", [])); res["tasks_scheduled"] = len(tj.get("scheduled", [])); res["tasks_errors"] = {k: v for k, v in (tj.get("errors") or {}).items() if v}
    r, dt = timed("/api/devices"); res["devices_http"], res["devices_s"] = r.status_code, dt
    devs = {d["id"]: d for d in r.json().get("devices", [])}
    res["devices"] = {k: {"status": v.get("status"), "online": v.get("online")} for k, v in devs.items()}
    r, dt = timed("/api/ops"); res["ops_http"], res["ops_s"] = r.status_code, dt; oj = r.json()
    res["host_online"] = oj.get("host", {}).get("online")
    res["aiops_ok"] = (oj.get("aiops") or {}).get("ok"); res["aiops_open_incidents"] = len((oj.get("aiops") or {}).get("open_incidents") or [])
    certs = oj.get("certificates") or {}
    res["certs_ok"] = certs.get("ok"); res["cert_timer"] = certs.get("timer")
    res["cert_min_days"] = min([c.get("days_left") for c in certs.get("certs", []) if isinstance(c.get("days_left"), (int, float))], default=None)
    res["voice_ok"] = (oj.get("voice") or {}).get("ok"); res["realtime_enabled"] = ((oj.get("voice") or {}).get("realtime") or {}).get("enabled")
    res["audit_count"] = len(oj.get("audit") or [])
    r, dt = timed("/api/projects"); res["projects_http"], res["projects_s"] = r.status_code, dt; pj = r.json()
    res["projects_count"] = len(pj.get("projects", []))
    r = cli.get("/api/notifications"); res["notif_http"] = r.status_code; res["notif_unread"] = r.json().get("unread")
    r = cli.get("/api/version"); res["version_http"] = r.status_code; res["version_available"] = r.json().get("available")
    r = cli.get("/api/events/history?limit=5"); res["events_http"] = r.status_code; res["events_count"] = len(r.json().get("events", []))
    r = cli.get("/releases/source.json"); res["source_http"] = r.status_code; res["source_ok"] = "天枢个人源" in r.text
    r = cli.get("/api/agents/hermes/sessions"); res["hermes_sessions_http"] = r.status_code; res["hermes_session_count"] = len(r.json().get("sessions", []))
    r = cli.get("/api/agents/dsh/sessions"); res["dsh_sessions_http"] = r.status_code; res["dsh_session_count"] = len(r.json().get("sessions", []))
    # 设备解锁 + 审计（不执行真实高危动作）
    r = cli.post("/api/security/unlock", headers=hdr, json={"password": PW}); res["unlock_http"] = r.status_code
    r = cli.get("/api/security/status"); res["elevated_now"] = r.json().get("elevated_remaining", 0) > 0

    secrets = []
    for f in ["/opt/data/.dsh/mobile-remote/auth-token", "/opt/data/.nexus_pass"]:
        try:
            val = open(f).read().strip()
            if val: secrets.append(val)
        except Exception: pass
    try:
        for line in open("/opt/data/.env"):
            if line.startswith("API_SERVER_KEY="):
                secrets.append(line.split("=", 1)[1].strip().strip('"').strip("'"))
    except Exception: pass
    assets = ["/", "/static/app.js", "/static/styles.css", "/static/index.html", "/manifest.webmanifest", "/sw.js"]
    leaked = []
    for a in assets:
        body = cli.get(a).text
        for s in secrets:
            if s and len(s) >= 8 and s in body: leaked.append(a)
        for needle in ["x-mobile-token", "API_SERVER_KEY=", "auth-token"]:
            if needle in body: leaked.append(f"{a}:{needle}")
    res["secret_leaks"] = sorted(set(leaked))
    res["manifest_ok"] = "天枢 Nexus" in cli.get("/manifest.webmanifest").text
    res["sw_http"] = cli.get("/sw.js").status_code
    res["pass"] = (
        res["http_redirect"].get("status") in (301, 302, 307, 308) and "https://" in res["http_redirect"].get("location", "")
        and res["noauth_agents"] == 401 and res["bad_password"] == 401 and res["forged_cookie"] == 401
        and res["login"] == 200 and res["csrf_issued"] and res["csrf_reject"] == 403
        and res["cookie_flags"].get("secure") and res["cookie_flags"].get("httponly") and res["cookie_flags"].get("samesite=strict")
        and all(res["security_headers"].values()) and not res["secret_leaks"]
        and res["hermes_status"] == EXPECT_HERMES and res["dsh_status"] == EXPECT_DSH
        and (res["devices"].get("zero", {}).get("online") == (EXPECT_ZERO == "online"))
        and res["projects_http"] == 200 and res["aiops_ok"] and res["certs_ok"]
        and res["version_http"] == 200 and res["events_http"] == 200 and res["source_http"] == 200 and res["source_ok"]
    )
json.dump(res, open(os.environ.get("NEXUS_CHECK_OUT", "/tmp/nexus_acceptance.json"), "w"), ensure_ascii=False, indent=1)
print(json.dumps(res, ensure_ascii=False, indent=1))
sys.exit(0 if res["pass"] else 1)
