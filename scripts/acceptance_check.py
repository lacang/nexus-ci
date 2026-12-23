#!/usr/bin/env python3
"""天枢 Nexus 非破坏性验收：鉴权、隔离、持久化、密钥泄漏、接口耗时。不发模型消息。"""
import json, os, sys, time
import httpx

BASE = os.environ.get("NEXUS_BASE", "http://120.53.91.20/nexus")
PW = open("/opt/data/.nexus_pass").read().strip()
TARGET_DSH = os.environ.get("NEXUS_EXPECT_DSH", "online")
TARGET_HERMES = os.environ.get("NEXUS_EXPECT_HERMES", "online")
res = {}

def c(): return httpx.Client(base_url=BASE, timeout=httpx.Timeout(30, connect=8), trust_env=False)

with c() as cli:
    res["noauth_agents"] = cli.get("/api/agents").status_code
    res["bad_password"] = cli.post("/api/login", json={"password": "definitely-wrong"}).status_code
    res["forged_cookie"] = cli.get("/api/agents", cookies={"nexus_session": "9999999999.deadbeef"}).status_code
    r = cli.post("/api/login", json={"password": PW})
    res["login"] = r.status_code
    res["cookie_flags"] = {k: (k.lower() in r.headers.get("set-cookie", "").lower()) for k in ["httponly", "samesite=strict", "path=/"]}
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
    res["devices"] = [(d["id"], d["online"]) for d in r.json().get("devices", [])]
    r, dt = timed("/api/ops"); res["ops_http"], res["ops_s"] = r.status_code, dt; oj = r.json()
    res["host_online"] = oj.get("host", {}).get("online")
    res["usage_hermes_sessions"] = (oj.get("usage", {}).get("hermes") or {}).get("sessions")
    res["usage_dsh_sessions"] = (oj.get("usage", {}).get("dsh") or {}).get("sessions")
    r, dt = timed("/api/notifications"); res["notif_http"], res["notif_s"] = r.status_code, dt; res["notif_unread"] = r.json().get("unread")
    r = cli.get("/api/agents/hermes/sessions"); res["hermes_sessions_http"] = r.status_code; res["hermes_session_count"] = len(r.json().get("sessions", []))
    r = cli.get("/api/agents/dsh/sessions"); res["dsh_sessions_http"] = r.status_code; res["dsh_session_count"] = len(r.json().get("sessions", []))

    # 密钥泄漏检查：抓取所有公开静态资产，确认不含上游口令与 API Key 值
    secrets = []
    for f in ["/opt/data/.dsh/mobile-remote/auth-token", "/opt/data/.nexus_pass"]:
        try: secrets.append(open(f).read().strip())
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
    res["expect"] = {"hermes": TARGET_HERMES, "dsh": TARGET_DSH}
    res["pass"] = (
        res["noauth_agents"] == 401 and res["bad_password"] == 401 and res["forged_cookie"] == 401
        and res["login"] == 200 and all(res["security_headers"].values()) and not res["secret_leaks"]
        and res["hermes_status"] == TARGET_HERMES and res["dsh_status"] == TARGET_DSH
    )
json.dump(res, open(os.environ.get("NEXUS_CHECK_OUT", "/tmp/nexus_acceptance.json"), "w"), ensure_ascii=False, indent=1)
print(json.dumps(res, ensure_ascii=False, indent=1))
sys.exit(0 if res["pass"] else 1)
