#!/usr/bin/env python3
"""Local deterministic E2E fixture for the WKWebView shells in CI.

Serves:
  /hermes/        basic-auth + password-login cookie + /chat + SSE + upload
  /hermes-auto/   same, page auto-sends a streaming message
  /dsh/           launch-token cookie + SPA-like page with session rows
  /dsh-auto/      same, page auto-sends + auto-uploads + deep-link row click
No production credentials or data are involved.
"""
import base64, http.server, json, os, re, socketserver, sys, threading, time, urllib.parse

PORT = int(os.environ.get("FIXTURE_PORT", "18765"))
LOG = os.environ.get("FIXTURE_LOG", "/tmp/fixture.log")
BASIC_USER = "wb"
BASIC_PASS = "fixture"
DASH_USER = "admin"
DASH_PASS = "fixture"
DSH_TOKEN = "fixturetoken"
UPLOAD_DIR = os.environ.get("FIXTURE_UPLOAD_DIR", "/tmp/fixture-uploads")
os.makedirs(UPLOAD_DIR, exist_ok=True)


def log(msg):
    line = time.strftime("%H:%M:%S ") + msg
    with open(LOG, "a") as f:
        f.write(line + "\n")
    print(line, flush=True)


def parse_cookies(header):
    out = {}
    for part in (header or "").split(";"):
        if "=" in part:
            k, v = part.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def hermes_page(prefix, auto):
    auto_js = ""
    if auto:
        auto_js = """
        setTimeout(function () {
          var p = document.getElementById('prompt');
          p.value = 'hello from simulator';
          document.getElementById('send').click();
        }, 900);
        setTimeout(function () {
          document.getElementById('hermesPick').click();
        }, 2600);
        """
    return f"""<!doctype html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Hermes Agent</title>
<style>
:root {{ color-scheme: dark; }}
* {{ box-sizing: border-box; }}
body {{ margin:0; font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text',sans-serif; background:#170d02; color:#fff; }}
header {{ padding:14px 16px; background:#1e1204; border-bottom:1px solid #3a2608; display:flex; align-items:center; gap:10px; }}
.logo {{ width:28px; height:28px; border-radius:8px; background:#ffac02; color:#170d02; font-weight:800; display:flex; align-items:center; justify-content:center; }}
.title {{ font-weight:700; font-size:16px; }}
.pill {{ margin-left:auto; font-size:11px; padding:3px 8px; border-radius:999px; background:#2a1a05; color:#ffac02; }}
.layout {{ display:flex; flex-direction:column; min-height:calc(100vh - 57px); }}
.sessionbar {{ padding:10px 16px; font-size:12px; color:#c9a96e; border-bottom:1px solid #2c1c06; }}
.messages {{ flex:1; padding:16px; display:flex; flex-direction:column; gap:12px; }}
.msg {{ max-width:88%; padding:10px 14px; border-radius:14px; font-size:14px; line-height:1.45; white-space:pre-wrap; }}
.msg.user {{ align-self:flex-end; background:#3a2708; color:#fff; }}
.msg.assistant {{ align-self:flex-start; background:#241704; border:1px solid #4a330a; color:#ffe8bd; }}
.status {{ font-size:11px; color:#c9a96e; padding:0 16px 6px; }}
.composer {{ display:flex; gap:8px; padding:10px 12px 16px; background:#1e1204; border-top:1px solid #3a2608; align-items:center; }}
textarea {{ flex:1; min-height:42px; max-height:110px; resize:none; border-radius:12px; border:1px solid #4a330a; background:#150b02; color:#fff; padding:10px 12px; font-size:15px; }}
button, label.file {{ border:0; border-radius:10px; background:#ffac02; color:#170d02; font-weight:700; padding:10px 12px; font-size:14px; }}
label.file {{ background:#2a1a05; color:#ffac02; }}
input[type=file] {{ position:absolute; width:1px; height:1px; opacity:0; }}
.uploaded {{ font-size:12px; color:#9be29b; padding:0 16px 8px; }}
a {{ color:#ffac02; }}
</style></head>
<body data-prefix="{prefix}" data-auto="{str(auto).lower()}">
<header><div class="logo">H</div><div class="title">Hermes Agent</div><span class="pill">完整功能 · WebView</span></header>
<div class="layout">
  <div class="sessionbar">会话 <b id="sessionId">preview-fitness</b> · 登录态已预注入</div>
  <div class="messages" id="messages">
    <div class="msg assistant">你好，这里是 Hermes 网页版完整功能预览。</div>
  </div>
  <div class="status" id="streamStatus">ready</div>
  <div class="uploaded" id="uploadResult"></div>
  <div class="composer">
    <button type="button" id="hermesPick" onclick="document.getElementById('hermesFile').click()">选择文件</button>
    <input id="hermesFile" type="file" aria-label="上传文件" style="display:none">
    <textarea id="prompt" aria-label="给 Hermes 发消息" placeholder="Message Hermes…"></textarea>
    <button id="send" aria-label="发送">发送</button>
  </div>
  <div style="padding:8px 16px 14px;font-size:12px"><a id="extLink" href="https://example.com/" target="_blank">外部链接（系统浏览器打开）</a></div>
</div>
<script>
(function () {{
  var base = location.origin + location.pathname.replace(/\\/chat\\/?$/, '');
  var sid = new URLSearchParams(location.search).get('resume') || 'new';
  document.getElementById('sessionId').textContent = sid;
  if (sid !== 'new') {{
    var m = document.createElement('div');
    m.className = 'msg user';
    m.textContent = '（历史会话 ' + sid + '）';
    document.getElementById('messages').appendChild(m);
  }}
  var streaming = false;
  function append(role, text) {{
    var d = document.createElement('div');
    d.className = 'msg ' + role;
    d.textContent = text;
    document.getElementById('messages').appendChild(d);
    window.scrollTo(0, document.body.scrollHeight);
    return d;
  }}
  document.getElementById('send').addEventListener('click', async function () {{
    if (streaming) return;
    var input = document.getElementById('prompt');
    var text = input.value.trim();
    if (!text) return;
    streaming = true;
    append('user', text);
    input.value = '';
    var bubble = append('assistant', '');
    var st = document.getElementById('streamStatus');
    st.textContent = 'streaming';
    window.__E2E_STATE__ = 'streaming';
    try {{
      var r = await fetch(base + '/api/send', {{
        method: 'POST', credentials: 'include',
        headers: {{'Content-Type': 'application/json'}},
        body: JSON.stringify({{text: text, session_id: sid}})
      }});
      var reader = r.body.getReader();
      var dec = new TextDecoder();
      var buf = '';
      while (true) {{
        var chunk = await reader.read();
        if (chunk.done) break;
        buf += dec.decode(chunk.value, {{stream: true}});
        var parts = buf.split('\\n\\n');
        buf = parts.pop();
        for (var i = 0; i < parts.length; i++) {{
          var line = parts[i].trim();
          if (line.indexOf('data: ') !== 0) continue;
          var data = line.slice(6);
          if (data === '[DONE]') continue;
          try {{
            var obj = JSON.parse(data);
            if (obj.delta) bubble.textContent += obj.delta;
          }} catch (e) {{}}
        }}
        window.scrollTo(0, document.body.scrollHeight);
      }}
      st.textContent = 'done';
      window.__E2E_STATE__ = 'done';
      append('assistant', 'STREAM_DONE');
    }} catch (e) {{
      st.textContent = 'error: ' + e;
      window.__E2E_STATE__ = 'error';
    }}
    streaming = false;
  }});
  document.getElementById('hermesFile').addEventListener('change', async function () {{
    var f = this.files && this.files[0];
    if (!f) return;
    var fd = new FormData();
    fd.append('file', f, f.name);
    var r = await fetch(base + '/api/upload', {{method: 'POST', credentials: 'include', body: fd}});
    var j = await r.json();
    document.getElementById('uploadResult').textContent = 'UPLOADED:' + j.name + ':' + j.bytes;
    window.__E2E_UPLOAD__ = j.name + ':' + j.bytes;
  }});
  {auto_js}
}})();
</script></body></html>"""


def dsh_page(prefix, auto):
    auto_js = ""
    if auto:
        auto_js = """
        setTimeout(function () {
          var row = document.querySelector('[data-row-key="session:preview-dsh-s2"]');
          if (row) row.click();
        }, 700);
        setTimeout(function () {
          var p = document.getElementById('dshPrompt');
          p.value = 'hello from simulator';
          document.getElementById('dshSend').click();
        }, 1300);
        setTimeout(function () {
          document.getElementById('dshPick').click();
        }, 3000);
        """
    return f"""<!doctype html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>DeepSeek Harness</title>
<style>
:root {{ color-scheme: light; }}
* {{ box-sizing:border-box; }}
body {{ margin:0; font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text',sans-serif; background:#f5f6f7; color:#1b1f24; }}
header {{ height:48px; display:flex; align-items:center; padding:0 14px; gap:10px; background:#fff; border-bottom:1px solid #e4e6e8; font-weight:650; }}
.brand {{ width:24px; height:24px; border-radius:7px; background:#4176e6; color:#fff; display:flex; align-items:center; justify-content:center; font-size:13px; }}
.pill {{ margin-left:auto; font-size:11px; padding:3px 8px; border-radius:999px; background:#e8f0ff; color:#0e3074; }}
.shell {{ display:flex; min-height:calc(100vh - 48px); }}
.sidebar {{ width:118px; background:#eceef0; padding:8px; border-right:1px solid #dde0e4; }}
.row {{ padding:9px 8px; border-radius:8px; font-size:12px; margin-bottom:4px; cursor:pointer; }}
.row.active {{ background:#fff; font-weight:650; }}
.main {{ flex:1; display:flex; flex-direction:column; padding:12px; background:#fff; }}
.msgs {{ flex:1; display:flex; flex-direction:column; gap:8px; padding:8px 0; }}
.msg {{ max-width:90%; padding:8px 11px; border-radius:12px; font-size:13px; white-space:pre-wrap; }}
.msg.user {{ align-self:flex-end; background:#e8f0ff; color:#12325f; }}
.msg.assistant {{ align-self:flex-start; background:#f5f6f7; border:1px solid #e4e6e8; }}
.status {{ font-size:11px; color:#6b7280; padding:4px 0; }}
.composer {{ display:flex; gap:6px; align-items:center; border:1px solid #dde0e4; border-radius:14px; padding:6px; }}
textarea {{ flex:1; min-height:38px; border:0; resize:none; font-size:14px; outline:none; }}
button {{ border:0; border-radius:10px; background:#4176e6; color:#fff; padding:9px 11px; font-size:12px; font-weight:650; }}
label.file {{ border-radius:10px; background:#eef1f5; color:#334155; padding:9px 10px; font-size:12px; }}
input[type=file] {{ position:absolute; width:1px; height:1px; opacity:0; }}
.uploaded {{ font-size:11px; color:#16794a; padding:4px 0; }}
</style></head>
<body data-prefix="{prefix}" data-auto="{str(auto).lower()}">
<header><div class="brand">D</div><div>DeepSeek Harness</div><span class="pill">完整功能 · WebView</span></header>
<div class="shell">
  <div class="sidebar" id="sidebar">
    <div style="font-size:10px;color:#6b7280;padding:4px 6px 8px">Super-agent Workspace</div>
    <div class="row active" data-row-key="session:preview-dsh-s1" onclick="pickSession('preview-dsh-s1')">preview-dsh-s1</div>
    <div class="row" data-row-key="session:preview-dsh-s2" onclick="pickSession('preview-dsh-s2')">preview-dsh-s2</div>
    <div class="row" data-row-key="session:preview-dsh-s3" onclick="pickSession('preview-dsh-s3')">preview-dsh-s3</div>
  </div>
  <div class="main">
    <div class="status">当前会话：<b id="activeSession">preview-dsh-s1</b> · 登录 Cookie 已持久化</div>
    <div class="msgs" id="dshMessages">
      <div class="msg assistant">这是 DSH 网页版完整功能预览。</div>
    </div>
    <div class="status" id="dshStreamStatus">ready</div>
    <div class="uploaded" id="dshUploadResult"></div>
    <div class="composer">
      <button type="button" id="dshPick" onclick="document.getElementById('dshFile').click()">选择文件</button>
      <input id="dshFile" type="file" aria-label="上传文件" style="display:none">
      <textarea id="dshPrompt" aria-label="发消息或创建任务"></textarea>
      <button id="dshSend" aria-label="发送">发送</button>
    </div>
    <div style="padding:8px 0 0;font-size:11px"><a id="dshextLink" href="https://example.com/" target="_blank">外部链接（系统浏览器打开）</a></div>
  </div>
</div>
<script>
(function () {{
  var base = location.origin + location.pathname.replace(/\\/?$/, '');
  var current = 'preview-dsh-s1';
  window.pickSession = function (id) {{
    current = id;
    document.getElementById('activeSession').textContent = id;
    document.querySelectorAll('.row').forEach(function (r) {{
      r.classList.toggle('active', r.getAttribute('data-row-key') === 'session:' + id);
    }});
    try {{
      localStorage.setItem('dsh.sessions.current', JSON.stringify({{sessionId: id}}));
    }} catch (e) {{}}
    window.__DSH_ACTIVE__ = id;
    try {{ fetch(base + '/api/event?name=pick&id=' + encodeURIComponent(id), {{method:'POST', credentials:'include'}}); }} catch (e) {{}}
  }};
  function append(role, text) {{
    var d = document.createElement('div');
    d.className = 'msg ' + role;
    d.textContent = text;
    document.getElementById('dshMessages').appendChild(d);
    return d;
  }}
  var streaming = false;
  document.getElementById('dshSend').addEventListener('click', async function () {{
    if (streaming) return;
    var input = document.getElementById('dshPrompt');
    var text = input.value.trim();
    if (!text) return;
    streaming = true;
    append('user', text);
    input.value = '';
    var bubble = append('assistant', '');
    var st = document.getElementById('dshStreamStatus');
    st.textContent = 'streaming';
    window.__E2E_STATE__ = 'streaming';
    try {{
      var r = await fetch(base + '/api/send', {{
        method: 'POST', credentials: 'include',
        headers: {{'Content-Type': 'application/json'}},
        body: JSON.stringify({{text: text, session_id: current}})
      }});
      var reader = r.body.getReader();
      var dec = new TextDecoder();
      var buf = '';
      while (true) {{
        var c = await reader.read();
        if (c.done) break;
        buf += dec.decode(c.value, {{stream: true}});
        var parts = buf.split('\\n\\n'); buf = parts.pop();
        for (var i = 0; i < parts.length; i++) {{
          var line = parts[i].trim();
          if (line.indexOf('data: ') !== 0) continue;
          var data = line.slice(6);
          if (data === '[DONE]') continue;
          try {{ var o = JSON.parse(data); if (o.delta) bubble.textContent += o.delta; }} catch (e) {{}}
        }}
      }}
      st.textContent = 'done';
      window.__E2E_STATE__ = 'done';
      append('assistant', 'STREAM_DONE');
    }} catch (e) {{
      st.textContent = 'error: ' + e;
    }}
    streaming = false;
  }});
  document.getElementById('dshFile').addEventListener('change', async function () {{
    var f = this.files && this.files[0];
    if (!f) return;
    var fd = new FormData();
    fd.append('file', f, f.name);
    var r = await fetch(base + '/api/upload', {{method: 'POST', credentials: 'include', body: fd}});
    var j = await r.json();
    document.getElementById('dshUploadResult').textContent = 'UPLOADED:' + j.name + ':' + j.bytes;
    window.__E2E_UPLOAD__ = j.name + ':' + j.bytes;
  }});
  {auto_js}
}})();
</script></body></html>"""


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        log("REQ " + (fmt % args))

    def _send(self, code, body=b"", ctype="text/html; charset=utf-8", headers=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (headers or []):
            self.send_header(k, v)
        self.end_headers()
        try:
            self.wfile.write(body)
        except Exception:
            pass

    def _basic_ok(self):
        h = self.headers.get("Authorization", "")
        if not h.startswith("Basic "):
            return False
        try:
            raw = base64.b64decode(h[6:]).decode()
        except Exception:
            return False
        return raw == f"{BASIC_USER}:{BASIC_PASS}"

    def _require_basic(self):
        if self._basic_ok():
            return True
        self._send(401, b"auth required", "text/plain", [("WWW-Authenticate", 'Basic realm="Hermes Fixture"')])
        return False

    def _cookie(self, name):
        return parse_cookies(self.headers.get("Cookie", "")).get(name)

    def _prefix(self, path):
        for p in ("/hermes-auto", "/hermes", "/dsh-auto", "/dsh"):
            if path == p or path.startswith(p + "/") or path.startswith(p + "?"):
                return p
        return None

    def do_GET(self):
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        q = urllib.parse.parse_qs(parsed.query)
        prefix = self._prefix(path)

        if prefix is None:
            self._send(404, b"not found", "text/plain")
            return

        if prefix.startswith("/hermes"):
            if not self._require_basic():
                return
            sub = path[len(prefix):] or "/"
            auto = prefix == "/hermes-auto"
            cookie = self._cookie("hermes_session_at")
            if sub in ("/auth/password-login",):
                self._send(404, b"method", "text/plain")
                return
            if sub in ("/login", "/login/"):
                body = f"<!doctype html><title>Sign in</title><form><input name=username><input name=password type=password></form><script>window.__HERMES_BASE_PATH__='{prefix}';</script>".encode()
                self._send(200, body)
                return
            if sub in ("/chat", "/chat/", "/sessions", "/", ""):
                if cookie != "fixture-ok":
                    log("hermes unauth redirect " + path)
                    self._send(302, b"", "text/plain", [("Location", prefix + "/login?next=" + urllib.parse.quote(prefix + "/chat"))])
                    return
                log("hermes auth page " + path)
                self._send(200, hermes_page(prefix, auto).encode())
                return
            if sub == "/api/me":
                if cookie != "fixture-ok":
                    self._send(401, b'{"error":"unauthenticated"}', "application/json")
                else:
                    self._send(200, b'{"user_id":"local","provider":"basic"}', "application/json")
                return
            if sub == "/api/upload":
                self._send(405, b"method", "text/plain")
                return
            self._send(404, b"not found hermes " + sub.encode(), "text/plain")
            return

        # DSH fixture
        sub = path[len(prefix):] or "/"
        auto = prefix == "/dsh-auto"
        cookie = self._cookie("dsh-auth-test")
        if sub in ("/", ""):
            if q.get("token", [""])[0] == DSH_TOKEN:
                log("dsh token login " + path)
                self._send(303, b"", "text/plain", [
                    ("Set-Cookie", "dsh-auth-test=fixture-ok; Path=/; Max-Age=86400; HttpOnly; SameSite=Lax"),
                    ("Location", prefix + "/"),
                ])
                return
            if cookie != "fixture-ok":
                self._send(401, b"dsh web authentication required; reopen the URL printed by dsh web.", "text/plain")
                return
            log("dsh auth page " + path)
            self._send(200, dsh_page(prefix, auto).encode())
            return
        if sub == "/api/upload":
            self._send(405, b"method", "text/plain")
            return
        if sub.startswith("/api/"):
            self._send(401, b"unauthorized", "text/plain")
            return
        self._send(404, b"not found dsh " + sub.encode(), "text/plain")

    def do_POST(self):
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        prefix = self._prefix(path)
        if prefix is None:
            self._send(404, b"not found", "text/plain")
            return
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length) if length > 0 else b""

        if prefix.startswith("/hermes"):
            if not self._require_basic():
                return
            sub = path[len(prefix):] or "/"
            if sub == "/auth/password-login":
                try:
                    obj = json.loads(body.decode() or "{}")
                except Exception:
                    obj = {}
                log("hermes login attempt user=" + str(obj.get("username")))
                if obj.get("username") == DASH_USER and obj.get("password") == DASH_PASS:
                    set_cookie = [
                        ("Set-Cookie", f"hermes_session_at=fixture-ok; Path={prefix}; Max-Age=43200; HttpOnly; SameSite=Lax"),
                        ("Set-Cookie", f"hermes_session_rt=fixture-rt; Path={prefix}; Max-Age=2592000; HttpOnly; SameSite=Lax"),
                        ("Set-Cookie", f"hermes_session_provider=basic; Path={prefix}; Max-Age=2592000; HttpOnly; SameSite=Lax"),
                    ]
                    self._send(200, b'{"ok":true,"next":"' + (prefix + "/").encode() + b'"}', "application/json", set_cookie)
                else:
                    self._send(401, b'{"detail":"Invalid credentials"}', "application/json")
                return
            if sub == "/api/send":
                if self._cookie("hermes_session_at") != "fixture-ok":
                    self._send(401, b"unauth", "text/plain")
                    return
                try:
                    text = json.loads(body.decode() or "{}").get("text", "")
                except Exception:
                    text = ""
                log("hermes send text=" + text[:40])
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream; charset=utf-8")
                self.send_header("Cache-Control", "no-cache")
                self.send_header("Connection", "close")
                self.end_headers()
                for delta in ("收到：", text, " · 流式完成"):
                    chunk = ("data: " + json.dumps({"delta": delta}, ensure_ascii=False) + "\n\n").encode()
                    try:
                        self.wfile.write(chunk); self.wfile.flush()
                    except Exception:
                        return
                    time.sleep(0.35)
                try:
                    self.wfile.write(b"data: [DONE]\n\n"); self.wfile.flush()
                except Exception:
                    pass
                return
            if sub == "/api/upload":
                if self._cookie("hermes_session_at") != "fixture-ok":
                    self._send(401, b"unauth", "text/plain")
                    return
                name = "upload.bin"
                m = re.search(rb'filename="([^"]+)"', body)
                if m:
                    name = m.group(1).decode("utf-8", "replace")
                log(f"hermes upload {name} bytes={len(body)}")
                out = json.dumps({"ok": True, "name": name, "bytes": len(body)}).encode()
                self._send(200, out, "application/json")
                return
            self._send(404, b"not found", "text/plain")
            return

        # DSH fixture
        sub = path[len(prefix):] or "/"
        if sub == "/api/event":
            log("dsh event " + parsed.query)
            self._send(200, b'{"ok":true}', "application/json")
            return
        if self._cookie("dsh-auth-test") != "fixture-ok":
            self._send(401, b"unauth", "text/plain")
            return
        if sub == "/api/send":
            try:
                text = json.loads(body.decode() or "{}").get("text", "")
            except Exception:
                text = ""
            log("dsh send text=" + text[:40])
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()
            for delta in ("收到：", text, " · DSH 流式完成"):
                chunk = ("data: " + json.dumps({"delta": delta}, ensure_ascii=False) + "\n\n").encode()
                try:
                    self.wfile.write(chunk); self.wfile.flush()
                except Exception:
                    return
                time.sleep(0.35)
            try:
                self.wfile.write(b"data: [DONE]\n\n"); self.wfile.flush()
            except Exception:
                pass
            return
        if sub == "/api/upload":
            name = "upload.bin"
            m = re.search(rb'filename="([^"]+)"', body)
            if m:
                name = m.group(1).decode("utf-8", "replace")
            log(f"dsh upload {name} bytes={len(body)}")
            out = json.dumps({"ok": True, "name": name, "bytes": len(body)}).encode()
            self._send(200, out, "application/json")
            return
        self._send(404, b"not found", "text/plain")


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def server_bind(self):
        # Skip HTTPServer.server_bind's socket.getfqdn() reverse lookup, which can
        # block for many seconds on CI runners without working reverse DNS.
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = host
        self.server_port = port


if __name__ == "__main__":
    server = Server(("127.0.0.1", PORT), Handler)
    log(f"fixture listening on 127.0.0.1:{PORT}")
    server.serve_forever()
