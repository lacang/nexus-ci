#!/usr/bin/env python3
import base64, json, os, subprocess, sys, time, urllib.request
from pathlib import Path
import websocket

BASE = os.environ.get("NEXUS_UI_BASE", "https://120.53.91.20:8082/nexus/")
OUT = Path(os.environ.get("NEXUS_UI_OUT", "/opt/data/nexus/docs/evidence"))
OUT.mkdir(parents=True, exist_ok=True)
PW = Path("/opt/data/.nexus_pass").read_text().strip()

def jget(path):
    return json.load(urllib.request.urlopen("http://127.0.0.1:9333" + path, timeout=5))

req = urllib.request.Request("http://127.0.0.1:9333/json/new?about:blank", method="PUT")
target = json.load(urllib.request.urlopen(req, timeout=5))
ws = websocket.create_connection(target["webSocketDebuggerUrl"], timeout=60)
mid = 0
events = []

def send(method, params=None):
    global mid
    mid += 1
    ws.send(json.dumps({"id": mid, "method": method, "params": params or {}}))
    while True:
        msg = json.loads(ws.recv())
        if msg.get("id") == mid:
            if "error" in msg:
                raise RuntimeError(f"{method}: {msg['error']}")
            return msg.get("result", {})
        events.append(msg)

def ev(expr):
    r = send("Runtime.evaluate", {"expression": expr, "returnByValue": True, "awaitPromise": True})
    res = r.get("result", {})
    if res.get("subtype") == "error" or r.get("exceptionDetails"):
        raise RuntimeError(f"eval failed: {expr[:80]} :: {json.dumps(r.get('exceptionDetails') or res, ensure_ascii=False)[:300]}")
    return res.get("value")

def wait_for(expr, timeout=40, label=""):
    t0 = time.time()
    last = None
    while time.time() - t0 < timeout:
        try:
            if ev(f"Boolean({expr})"):
                return True
        except Exception as e:
            last = e
        time.sleep(0.4)
    print(f"WAIT FAIL {label or expr[:60]} after {timeout}s last={last}", file=sys.stderr)
    return False

def shot(name):
    r = send("Page.captureScreenshot", {"format": "png"})
    (OUT / name).write_bytes(base64.b64decode(r["data"]))
    print("shot", name)

def metrics(label):
    m = ev("""(() => { const d=document.documentElement; const active=document.querySelector('.page.active');
      const hud=document.querySelector('.page.active .hero h1');
      return {view: window.__nexus_view || '', sw:d.scrollWidth, iw:window.innerWidth, bodyW:document.body.scrollWidth,
        title: hud ? hud.innerText : '', cards: active ? active.querySelectorAll('.card').length : 0,
        height: Math.round(d.scrollHeight), appH: window.innerHeight}; })()""")
    m["overflow"] = m["sw"] > m["iw"] + 1
    print("metrics", label, json.dumps(m, ensure_ascii=False))
    return m

results = {}
send("Page.enable"); send("Runtime.enable"); send("Log.enable"); send("Network.enable")
send("Emulation.setDeviceMetricsOverride", {"width": 390, "height": 844, "deviceScaleFactor": 2, "mobile": True})
send("Emulation.setTouchEmulationEnabled", {"enabled": True, "maxTouchPoints": 5})
send("Page.navigate", {"url": BASE})
wait_for("document.readyState==='complete' && !!document.querySelector('#login')", 25, "login page")
wait_for("!document.querySelector('#login').classList.contains('hidden')", 10, "login visible")
time.sleep(0.5)
shot("01-login.png")
results["login_overflow"] = metrics("login")

# login via fetch so HttpOnly cookie lands in the browser
r = ev("fetch('api/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({password:%s})}).then(r=>r.status)" % json.dumps(PW))
results["login_status"] = r
send("Page.navigate", {"url": BASE})
wait_for("!document.querySelector('#app').classList.contains('hidden') && !!document.querySelector('#view-home .agent-card')", 40, "home")
time.sleep(0.6)
results["home"] = metrics("home")
results["home_agents"] = ev("Array.from(document.querySelectorAll('#view-home .agent-name')).map(x=>x.innerText)")
shot("02-home.png")

# tasks
ev("document.querySelector('.tab[data-view=\"tasks\"]').click()")
wait_for("document.querySelector('#view-tasks.active') && (document.querySelector('#view-tasks .task-card') || document.querySelector('#view-tasks .empty'))", 30, "tasks")
time.sleep(0.6)
results["tasks"] = metrics("tasks")
results["tasks_text"] = ev("document.querySelector('#view-tasks').innerText.slice(0,300)")
shot("03-tasks.png")
# 工程中心
ev("document.querySelector('[data-action=\"task-mode\"][data-mode=\"projects\"]').click()")
wait_for("document.querySelector('#view-tasks .agent-chip.nexus') && document.querySelectorAll('#view-tasks .task-card').length>0", 25, "projects")
time.sleep(0.4)
results["projects_count"] = ev("document.querySelectorAll('#view-tasks .task-card').length")
results["projects_text"] = ev("document.querySelector('#view-tasks').innerText.slice(0,240)")
shot("13-projects.png")
ev("document.querySelector('[data-action=\"task-mode\"][data-mode=\"tasks\"]').click()")
time.sleep(0.4)

# devices
ev("document.querySelector('.tab[data-view=\"devices\"]').click()")
wait_for("document.querySelectorAll('#view-devices .device-card').length>=5", 30, "devices")
time.sleep(0.4)
results["devices"] = metrics("devices")
results["devices_text"] = ev("Array.from(document.querySelectorAll('#view-devices .device-name')).map(x=>x.innerText)")
results["devices_zero_online"] = ev("document.querySelector('#view-devices').innerText.includes('天枢 0.4.8')")
shot("04-devices.png")

# ops
ev("document.querySelector('.tab[data-view=\"ops\"]').click()")
wait_for("document.querySelector('#view-ops.active') && (document.querySelector('#view-ops .metric-card') || document.querySelector('#view-ops .err-box'))", 30, "ops")
time.sleep(0.6)
results["ops"] = metrics("ops")
results["ops_metric"] = ev("Array.from(document.querySelectorAll('#view-ops .metric-value')).map(x=>x.innerText)")
results["ops_has_aiops"] = ev("document.querySelector('#view-ops').innerText.includes('太医 AIOps')")
results["ops_has_certs"] = ev("document.querySelector('#view-ops').innerText.includes('证书状态')")
results["ops_has_voice"] = ev("document.querySelector('#view-ops').innerText.includes('语音基础设施')")
shot("05-ops.png")

# messages
ev("document.querySelector('#btnMessages').click()")
wait_for("document.querySelector('#view-messages.active') && (document.querySelector('#view-messages .notif-item') || document.querySelector('#view-messages .empty'))", 20, "messages")
time.sleep(0.4)
results["messages"] = metrics("messages")
shot("06-messages.png")

# chat (Hermes) + switch agent mid-stream
ev("document.querySelector('.tab[data-view=\"chat\"]').click()")
wait_for("document.querySelector('#view-chat.active') && document.querySelector('.agent-pill.active')", 20, "chat")
wait_for("document.querySelector('#view-chat.active') && state.chats[state.currentAgent].loadedFor === state.chats[state.currentAgent].sessionId", 30, "chat loaded")
time.sleep(0.4)
results["chat"] = metrics("chat")
ev("document.querySelector('#chatNewBtn').click()")
time.sleep(1.2)
results["hermes_new_sid"] = ev("state.chats.hermes.sessionId")
ev("""(() => { const ta=document.querySelector('#chatInput'); ta.value='只回复四个字：界面通过'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#btnSend').click(); })()""")
time.sleep(1.0)
results["hermes_streaming_after_send"] = ev("state.chats.hermes.streaming")
shot("07-chat-streaming.png")
# 对话期间切换智能体
ev("document.querySelector('.agent-pill[data-agent=\"dsh\"]').click()")
wait_for("state.currentAgent==='dsh' && document.querySelector('.agent-pill.active').dataset.agent==='dsh'", 10, "switch to dsh")
time.sleep(0.8)
results["switched_to_dsh"] = ev("state.currentAgent")
shot("08-chat-dsh.png")
ev("document.querySelector('.agent-pill[data-agent=\"hermes\"]').click()")
wait_for("state.currentAgent==='hermes'", 10, "switch back hermes")
wait_for("state.chats.hermes.streaming===false && state.chats.hermes.messages.some(m=>m.role==='assistant' && m.text.length>0)", 90, "hermes reply")
results["hermes_ui_reply"] = ev("(() => { const ms=state.chats.hermes.messages.filter(m=>m.role==='assistant'); return ms.length ? ms[ms.length-1].text : ''; })()")
wait_for("state.chats.hermes.streaming===false", 10, "hermes idle")
time.sleep(0.4)
shot("09-chat-hermes-done.png")

# DSH UI chat
ev("document.querySelector('.agent-pill[data-agent=\"dsh\"]').click()")
wait_for("state.currentAgent==='dsh' && state.chats.dsh.loadedFor === state.chats.dsh.sessionId", 30, "dsh loaded")
ev("document.querySelector('#chatNewBtn').click()")
time.sleep(1.2)
results["dsh_new_sid"] = ev("state.chats.dsh.sessionId")
ev("""(() => { const ta=document.querySelector('#chatInput'); ta.value='只回复四个字：界面通过'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#btnSend').click(); })()""")
time.sleep(1.0)
shot("10-chat-dsh-streaming.png")
wait_for("state.chats.dsh.streaming===false && state.chats.dsh.messages.some(m=>m.role==='assistant' && m.text.length>0)", 90, "dsh reply")
results["dsh_ui_reply"] = ev("(() => { const ms=state.chats.dsh.messages.filter(m=>m.role==='assistant'); return ms.length ? ms[ms.length-1].text : ''; })()")
time.sleep(0.4)
shot("11-chat-dsh-done.png")
results["chat_done"] = metrics("chat")

# sessions sheet
ev("document.querySelector('#chatSessionsBtn').click()")
wait_for("!document.querySelector('#sheet').classList.contains('hidden') && document.querySelectorAll('#sheet .session-item').length>0", 10, "sessions sheet")
time.sleep(0.4)
results["sessions_sheet_count"] = ev("document.querySelectorAll('#sheet .session-item').length")
shot("12-sessions.png")
ev("document.querySelector('#sheetClose').click()")

# console errors
errs = []
for e in events:
    if e.get("method") == "Runtime.exceptionThrown":
        errs.append(str(e.get("params", {}).get("exceptionDetails", {}).get("text"))[:200])
    elif e.get("method") == "Log.entryAdded":
        ent = e.get("params", {}).get("entry", {})
        if ent.get("level") in ("error",) and "Failed to load resource" not in ent.get("text", ""):
            errs.append(ent.get("text", "")[:200])
results["console_errors"] = errs[:20]
json.dump(results, open(OUT / "ui_check.json", "w"), ensure_ascii=False, indent=1)
print(json.dumps({k: results[k] for k in ("login_status", "switched_to_dsh", "hermes_ui_reply", "dsh_ui_reply", "console_errors", "sessions_sheet_count", "projects_count", "devices_zero_online", "ops_has_aiops", "ops_has_certs", "ops_has_voice") if k in results}, ensure_ascii=False, indent=1))
print("OVERFLOWS", [(k, v.get("overflow")) for k, v in results.items() if isinstance(v, dict) and "overflow" in v])
ws.close()
