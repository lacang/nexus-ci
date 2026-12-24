#!/usr/bin/env python3
"""M2 protocol probe for the isolated Hermes 1.1.0 instance (/api/ws JSON-RPC).

Reads test-only credentials from 600 files, never prints or records them.
Only talks to 127.0.0.1:19419 (WS/REST) and 127.0.0.1:19420 (mock scenario control).
Writes redacted frames to frames.jsonl and a structured summary.json next to this script.
"""
from __future__ import annotations

import argparse
import asyncio
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import websockets
from websockets.exceptions import ConnectionClosed, InvalidStatus

BASE = Path("/opt/data/hermes-test-instance")
OUT = Path(__file__).resolve().parent
REST = "http://127.0.0.1:19419"
MOCK = "http://127.0.0.1:19420"
WS_URL = "ws://127.0.0.1:19419/api/ws"
TOKEN_FILE = BASE / "home" / "webapp" / "session-token"
MOCK_KEY_FILE = BASE / "secrets" / "mock_llm_key"

SECRET_VALUES: list[str] = []
for p in (TOKEN_FILE, MOCK_KEY_FILE, BASE / "secrets" / "dashboard_password",
          BASE / "secrets" / "dashboard_secret"):
    try:
        v = p.read_text(encoding="utf-8").strip()
        if v:
            SECRET_VALUES.append(v)
    except OSError:
        pass
WS_TOKEN = TOKEN_FILE.read_text(encoding="utf-8").strip()
MOCK_KEY = MOCK_KEY_FILE.read_text(encoding="utf-8").strip()

REDACT_KEY_EXACT = {
    "token", "ticket", "password", "secret", "authorization", "cookie", "set-cookie",
    "api_key", "api-key", "apikey", "access_token", "refresh_token", "client_secret",
    "install_key", "preview_key", "session_token", "ws_token", "x-hermes-session-token",
    "x-hermes-gateway-ticket", "x-device-token", "device_token",
}
REDACT_PATTERNS = [
    (re.compile(r"(?i)\b(bearer)\s+[A-Za-z0-9._~+/=-]{8,}"), r"\1 [REDACTED]"),
    (re.compile(r"\b(?:sk|hmb|hdk|acg|ghp|gho|xoxb|xoxp|AIza)[-_A-Za-z0-9]{8,}\b"), "[REDACTED]"),
    (re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"), "[EMAIL_REDACTED]"),
]


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def redact_text(text: str) -> str:
    for sec in SECRET_VALUES:
        if sec and sec in text:
            text = text.replace(sec, "[REDACTED]")
    for pat, repl in REDACT_PATTERNS:
        text = pat.sub(repl, text)
    return text


def _is_sensitive_key(key: str) -> bool:
    k = key.lower()
    return k in REDACT_KEY_EXACT or k.endswith("_token") or k.endswith("_ticket") or "password" in k or "secret" in k


def sanitize(obj, depth: int = 0):
    if depth > 12:
        return "[depth-limited]"
    if isinstance(obj, dict):
        out = {}
        for k, v in obj.items():
            if isinstance(k, str) and _is_sensitive_key(k):
                out[k] = "[REDACTED]"
            else:
                out[k] = sanitize(v, depth + 1)
        return out
    if isinstance(obj, list):
        return [sanitize(v, depth + 1) for v in obj]
    if isinstance(obj, str):
        s = redact_text(obj)
        if len(s) > 1800:
            s = s[:1800] + f"...[truncated {len(obj)} chars]"
        return s
    return obj


def sanitize_frame(frame: dict) -> dict:
    f = sanitize(frame)
    # Elide the bulky skin palette in gateway.ready while keeping its identity fields.
    if f.get("method") == "event" and isinstance(f.get("params"), dict) and f["params"].get("type") == "gateway.ready":
        payload = f["params"].get("payload")
        if isinstance(payload, dict):
            skin = payload.get("skin")
            if isinstance(skin, dict):
                payload["skin"] = {"name": skin.get("name"), "_elided": "full skin palette omitted from recording"}
            if isinstance(payload.get("profile_skins"), dict):
                payload["profile_skins"] = {k: {"_elided": True} for k in payload["profile_skins"]}
    return f


class Journal:
    def __init__(self, path: Path):
        self.path = path
        self.fh = path.open("w", encoding="utf-8")
        self.n = 0

    def add(self, label: str, direction: str, frame: dict):
        self.n += 1
        rec = {"n": self.n, "ts": now_iso(), "label": label, "dir": direction, "frame": sanitize_frame(frame)}
        self.fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
        self.fh.flush()
        return rec

    def close(self):
        self.fh.close()


def http_call(method: str, url: str, *, headers: dict | None = None, body: dict | None = None,
              timeout: float = 10.0) -> dict:
    hdrs = dict(headers or {})
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        hdrs.setdefault("Content-Type", "application/json")
    req = urllib.request.Request(url, data=data, method=method, headers=hdrs)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw = r.read().decode("utf-8", "replace")
            status = r.status
            resp_headers = dict(r.headers.items())
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        status = e.code
        resp_headers = dict(e.headers.items()) if e.headers else {}
    try:
        parsed = json.loads(raw) if raw else None
    except Exception:
        parsed = raw[:1000]
    return {"status": status, "body": parsed, "headers": resp_headers}


def set_mock_scenario(name: str, **params) -> dict:
    r = http_call("POST", f"{MOCK}/__control/scenario",
                  headers={"Authorization": f"Bearer {MOCK_KEY}"},
                  body={"scenario": name, "params": params})
    if r["status"] != 200:
        raise RuntimeError(f"scenario set failed: {r['status']} {r['body']}")
    return r["body"]


def rest_probe(summary: dict, journal: Journal):
    token_headers = {"X-Hermes-Session-Token": WS_TOKEN}
    out = []
    tests = [
        ("health_unauth", "GET", "/api/health", {}),
        ("status_unauth", "GET", "/api/status", {}),
        ("model_info_unauth", "GET", "/api/model/info", {}),
        ("model_options_unauth", "GET", "/api/model/options", {}),
        ("auth_providers_unauth", "GET", "/api/auth/providers", {}),
        ("ws_ticket_unauth", "POST", "/api/auth/ws-ticket", {}),
        ("ws_ticket_with_token", "POST", "/api/auth/ws-ticket", token_headers),
        ("auth_me_with_token", "GET", "/api/auth/me", token_headers),
        ("auth_providers_with_token", "GET", "/api/auth/providers", token_headers),
        ("model_options_with_token", "GET", "/api/model/options", token_headers),
        ("socket_ticket_unauth", "POST", "/api/webapp/socket-ticket?socket=gateway", {}),
        ("socket_ticket_with_token", "POST", "/api/webapp/socket-ticket?socket=gateway", token_headers),
        ("session_detail_with_token", "GET", "/api/sessions/nonexistent-m2", token_headers),
    ]
    for label, method, path, headers in tests:
        r = http_call(method, REST + path, headers=headers)
        body = r["body"]
        if isinstance(body, dict) and "ticket" in body:
            body = {**body, "ticket": f"[REDACTED len={len(str(body.get('ticket','')))}]"}
        rec = {"label": label, "method": method, "path": path, "auth": bool(headers), "status": r["status"],
               "body": sanitize(body), "body_keys": sorted(body.keys()) if isinstance(body, dict) else None}
        out.append(rec)
        journal.add(label, "rest_response", {"method": method, "path": path, "status": r["status"],
                                             "body": sanitize(body)})
    # 409 client_upgrade_required via REST PATCH with empty body (no fence fields)
    r = http_call("PATCH", REST + "/api/sessions/nonexistent-m2",
                  headers={**token_headers, "Content-Type": "application/json"}, body={})
    rec = {"label": "session_mutate_no_fence", "method": "PATCH",
           "path": "/api/sessions/{id}", "auth": True, "status": r["status"],
           "body": sanitize(r["body"])}
    out.append(rec)
    journal.add("session_mutate_no_fence", "rest_response",
                {"method": "PATCH", "path": "/api/sessions/{id}", "status": r["status"], "body": sanitize(r["body"])})
    summary["rest"] = out


class ProbeWS:
    def __init__(self, journal: Journal, label: str, url: str, subprotocols: list[str], *,
                 approval_policy: str | None = None, clarify_policy: dict | None = None):
        self.journal = journal
        self.label = label
        self.url = url
        self.subprotocols = subprotocols
        self.approval_policy = approval_policy
        self.clarify_policy = clarify_policy
        self.auto_clarify = False
        self.clarify_answer = "A"
        self.answered_prompts: set[str] = set()
        self.answer_tasks: set[asyncio.Task] = set()
        self.ws = None
        self.rid = 0
        self.pending: dict[int, asyncio.Future] = {}
        self.events: list[dict] = []
        self.server_requests: list[dict] = []
        self.cond = asyncio.Condition()
        self.ready_future: asyncio.Future | None = None
        self.reader_task: asyncio.Task | None = None
        self.sent_lock = asyncio.Lock()
        self.closed = False
        self.negotiated_subprotocol = None

    async def connect(self, timeout: float = 8.0):
        self.ws = await websockets.connect(
            self.url, subprotocols=self.subprotocols or None, open_timeout=timeout,
            max_size=16 * 1024 * 1024, ping_interval=None,
        )
        self.negotiated_subprotocol = self.ws.subprotocol
        self.ready_future = asyncio.get_running_loop().create_future()
        self.reader_task = asyncio.create_task(self._reader())
        ready = await asyncio.wait_for(self.ready_future, timeout=timeout)
        return ready

    async def _send_obj(self, obj: dict):
        if self.ws is None or self.closed:
            raise ConnectionError("ws closed")
        async with self.sent_lock:
            await self.ws.send(json.dumps(obj, ensure_ascii=False))

    async def _reader(self):
        try:
            async for raw in self.ws:
                try:
                    obj = json.loads(raw)
                except Exception:
                    self.journal.add(self.label, "from_server_raw", {"raw": raw[:500]})
                    continue
                if obj.get("method") == "event":
                    self.journal.add(self.label, "from_server", obj)
                    self.events.append(obj)
                    et = obj.get("params", {}).get("type")
                    if et == "gateway.ready" and self.ready_future and not self.ready_future.done():
                        self.ready_future.set_result(obj)
                    if et == "clarify.request" and self.auto_clarify:
                        t = asyncio.create_task(self._answer_clarify_event(obj))
                        self.answer_tasks.add(t); t.add_done_callback(self.answer_tasks.discard)
                    elif et == "approval.request" and self.approval_policy in ("once", "session", "always", "deny"):
                        t = asyncio.create_task(self._answer_approval_event(obj))
                        self.answer_tasks.add(t); t.add_done_callback(self.answer_tasks.discard)
                    async with self.cond:
                        self.cond.notify_all()
                elif "id" in obj and "method" in obj:
                    self.server_requests.append(obj)
                    self.journal.add(self.label, "from_server_request", obj)
                    await self._answer_server_request(obj)
                elif "id" in obj:
                    self.journal.add(self.label, "from_server", obj)
                    fut = self.pending.pop(obj.get("id"), None)
                    if fut and not fut.done():
                        fut.set_result(obj)
                else:
                    self.journal.add(self.label, "from_server_other", obj)
        except (ConnectionClosed, asyncio.CancelledError):
            pass
        except Exception as e:
            self.journal.add(self.label, "reader_error", {"error": type(e).__name__, "detail": str(e)[:300]})
        finally:
            self.closed = True
            if self.ready_future and not self.ready_future.done():
                self.ready_future.set_exception(ConnectionError("closed before gateway.ready"))
            for fut in self.pending.values():
                if not fut.done():
                    fut.set_exception(ConnectionError("ws closed"))
            async with self.cond:
                self.cond.notify_all()

    async def _answer_server_request(self, frame: dict):
        req_id = frame.get("id")
        method = frame.get("method")
        params = frame.get("params") or {}
        result = None
        if method == "approval":
            policy = self.approval_policy or "reject"
            if policy in ("once", "session", "always", "deny"):
                result = {"choice": policy}
            else:
                result = {"choice": "deny"}
        elif method == "clarify":
            qs = params.get("questions") or []
            answers = {}
            for q in qs:
                if isinstance(q, dict):
                    qid = q.get("qid") or q.get("id") or q.get("question")
                    if qid:
                        choices = q.get("choices") or []
                        answers[qid] = choices[0] if choices else "NHK-M2 synthetic answer"
            result = {"answers": answers, "outcome": "submitted"}
        if result is not None:
            resp = {"jsonrpc": "2.0", "id": req_id, "result": result}
            self.journal.add(self.label, "to_server", resp)
            await self._send_obj(resp)
        else:
            resp = {"jsonrpc": "2.0", "id": req_id,
                    "error": {"code": -32601, "message": f"client does not implement server request {method}"}}
            self.journal.add(self.label, "to_server", resp)
            await self._send_obj(resp)

    async def _answer_clarify_event(self, frame: dict):
        params = frame.get("params") or {}
        payload = params.get("payload") or {}
        sid = params.get("session_id", "")
        prompt_id = payload.get("prompt_id") or ""
        gen = payload.get("execution_generation", params.get("execution_generation"))
        if not sid or not prompt_id or not isinstance(gen, int) or prompt_id in self.answered_prompts:
            return
        self.answered_prompts.add(prompt_id)
        try:
            await self.request("clarify.respond", {
                "session_id": sid, "execution_generation": gen, "prompt_id": prompt_id,
                "answer": self.clarify_answer}, timeout=15)
        except Exception as e:
            self.journal.add(self.label, "answer_error", {"method": "clarify.respond",
                                                           "error": type(e).__name__, "detail": str(e)[:200]})

    async def _answer_approval_event(self, frame: dict):
        params = frame.get("params") or {}
        payload = params.get("payload") or {}
        sid = params.get("session_id", "")
        prompt_id = payload.get("prompt_id") or payload.get("request_id") or ""
        gen = payload.get("execution_generation", params.get("execution_generation"))
        if not sid or not prompt_id or not isinstance(gen, int) or prompt_id in self.answered_prompts:
            return
        self.answered_prompts.add(prompt_id)
        choice = self.approval_policy if self.approval_policy in ("once", "session", "always", "deny") else "deny"
        try:
            await self.request("approval.respond", {
                "session_id": sid, "execution_generation": gen, "prompt_id": prompt_id,
                "choice": choice}, timeout=15)
        except Exception as e:
            self.journal.add(self.label, "answer_error", {"method": "approval.respond",
                                                           "error": type(e).__name__, "detail": str(e)[:200]})

    async def request(self, method: str, params: dict | None = None, *, timeout: float = 30.0) -> dict:
        self.rid += 1
        rid = self.rid
        frame = {"jsonrpc": "2.0", "id": rid, "method": method, "params": params or {}}
        self.journal.add(self.label, "to_server", frame)
        fut = asyncio.get_running_loop().create_future()
        self.pending[rid] = fut
        await self._send_obj(frame)
        try:
            return await asyncio.wait_for(fut, timeout=timeout)
        finally:
            self.pending.pop(rid, None)

    async def wait_event(self, predicate, timeout: float = 40.0) -> dict:
        deadline = time.monotonic() + timeout
        idx = 0
        while True:
            for ev in self.events[idx:]:
                if predicate(ev):
                    return ev
            idx = len(self.events)
            rem = deadline - time.monotonic()
            if rem <= 0:
                raise asyncio.TimeoutError("event wait timed out")
            async with self.cond:
                try:
                    await asyncio.wait_for(self.cond.wait(), timeout=rem)
                except asyncio.TimeoutError:
                    raise asyncio.TimeoutError("event wait timed out")

    async def close(self):
        self.closed = True
        for t in list(self.answer_tasks):
            t.cancel()
        if self.ws is not None:
            try:
                await self.ws.close()
            except Exception:
                pass
        if self.reader_task:
            self.reader_task.cancel()
            try:
                await self.reader_task
            except Exception:
                pass


def ev_type(frame: dict) -> str:
    p = frame.get("params")
    if isinstance(p, dict) and "type" in p:
        return p.get("type", "")
    return frame.get("type", "") if isinstance(frame.get("type"), str) else ""


def ev_session(frame: dict) -> str:
    p = frame.get("params")
    if isinstance(p, dict) and p.get("session_id"):
        return p.get("session_id", "")
    return frame.get("session_id", "") if isinstance(frame.get("session_id"), str) else ""


def ev_summary(frame: dict) -> dict:
    p = frame.get("params", {})
    payload = p.get("payload") or {}
    out = {"type": p.get("type"), "seq": p.get("seq"), "session_id": p.get("session_id"),
           "payload_keys": sorted(payload.keys()) if isinstance(payload, dict) else None}
    if isinstance(payload, dict):
        # Small selected fields useful for alignment; full sanitized frame is in frames.jsonl.
        for k in ("status", "turn_id", "tool_id", "name", "text", "title", "error", "partial",
                  "recoverable", "finish_reason", "segment", "offset", "usage", "summary"):
            if k in payload:
                v = sanitize(payload[k])
                if isinstance(v, str) and len(v) > 200:
                    v = v[:200] + "..."
                out[k] = v
    return out


def delta_text(events: list[dict], sid: str) -> str:
    parts = []
    for ev in events:
        if ev_type(ev) == "message.delta" and ev_session(ev) == sid:
            t = (ev.get("params", {}).get("payload") or {}).get("text")
            if isinstance(t, str):
                parts.append(t)
    return "".join(parts)


async def create_session(ws: ProbeWS, source: str, request_id: str) -> dict:
    resp = await ws.request("session.create", {
        "request_id": request_id,
        "source": source,
        "client": {"name": "nexus-probe", "version": "m2", "kind": "webapp"},
    })
    return resp


async def wait_generation(ws: ProbeWS, sid: str, timeout: float = 8.0) -> int:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for ev in reversed(ws.events):
            if ev_session(ev) != sid:
                continue
            p = ev.get("params") or {}
            payload = p.get("payload") or {}
            for cand in (p.get("execution_generation"), payload.get("execution_generation")):
                if isinstance(cand, int) and not isinstance(cand, bool) and cand > 0:
                    return cand
        await asyncio.sleep(0.1)
    raise TimeoutError(f"no execution_generation seen for session {sid}")


async def submit_and_wait(ws: ProbeWS, sid: str, text: str, *, label: str, timeout: float = 45.0,
                          wait_after: float = 1.2, extra: dict | None = None) -> dict:
    start = len(ws.events)
    params = {"session_id": sid, "text": text, "submission_id": f"sub-{label}-{int(time.time()*1000)}"}
    if extra:
        params.update(extra)
    resp = await ws.request("prompt.submit", params, timeout=20)
    result = resp.get("result")
    error = resp.get("error")
    completed = None
    timed_out = False
    try:
        completed = await ws.wait_event(
            lambda ev: ev_type(ev) == "message.complete" and ev_session(ev) == sid, timeout=timeout)
    except asyncio.TimeoutError:
        timed_out = True
    await asyncio.sleep(wait_after)
    events = [e for e in ws.events[start:] if ev_session(e) in ("", sid)]
    return {
        "label": label, "session_id": sid, "prompt_text": text, "submit_result": sanitize(result),
        "submit_error": sanitize(error), "timed_out": timed_out,
        "events": [ev_summary(e) for e in events],
        "event_types": [ev_type(e) for e in events],
        "delta_text": delta_text(events, sid),
        "complete": sanitize(completed) if completed else None,
    }


async def main_async(args) -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    frames_path = OUT / ("frames.jsonl" if not args.suffix else f"frames{args.suffix}.jsonl")
    journal = Journal(frames_path)
    run_id = f"m2-{int(time.time())}"
    summary: dict = {"generated_at": now_iso(), "probe": "probe_ws.py", "run_id": run_id, "instance": {
        "base": str(BASE), "ws_url": WS_URL, "mock_url": MOCK,
        "hermes_version": None, "ws_token_file": str(TOKEN_FILE) + " (value never recorded)",
    }, "handshake": {}, "runtime": {}, "sessions": {}, "turns": [], "controls": {}, "replay": {},
        "approval_clarify": {}, "rest": [], "epoch_restart": {}}

    # --- REST probes (unauthenticated + loopback test token) ---
    rest_probe(summary, journal)
    health = http_call("GET", REST + "/api/health")
    summary["instance"]["hermes_version"] = (health.get("body") or {}).get("version") if isinstance(health.get("body"), dict) else None

    # --- Handshake failures (no token / bad token / bad ticket) ---
    hs = summary["handshake"]
    for label, url, subs in [
        ("no_token", WS_URL, ["hermes-gateway-v1"]),
        ("bad_token", WS_URL + "?token=invalid-synthetic-token", ["hermes-gateway-v1"]),
        ("bad_ticket", WS_URL + "?ticket=invalid-synthetic-ticket", ["hermes-gateway-v1"]),
    ]:
        try:
            async with websockets.connect(url, subprotocols=subs, open_timeout=8) as ws:
                hs[label] = {"connected": True, "subprotocol": ws.subprotocol}
        except InvalidStatus as e:
            resp = getattr(e, "response", None)
            hs[label] = {"connected": False, "http_status": getattr(resp, "status_code", None)}
        except Exception as e:
            hs[label] = {"connected": False, "error": type(e).__name__, "detail": str(e)[:200]}
    # ticket via loopback socket-ticket, offered as subprotocol (gated-style browser/mobile pattern)
    ticket_resp = http_call("POST", REST + "/api/webapp/socket-ticket?socket=gateway",
                            headers={"X-Hermes-Session-Token": WS_TOKEN})
    t_body = ticket_resp.get("body") if isinstance(ticket_resp.get("body"), dict) else {}
    ticket = t_body.get("ticket", "")
    hs["socket_ticket_mint"] = {"status": ticket_resp["status"], "ttl_seconds": t_body.get("ttl_seconds"),
                                "ticket_len": len(ticket), "keys": sorted(t_body.keys())}
    ticket_ws = None
    if ticket:
        try:
            ticket_ws = ProbeWS(journal, "handshake_ticket", WS_URL,
                                ["hermes-gateway-v1", f"hermes-gateway-ticket.{ticket}"])
            ready = await ticket_ws.connect()
            hs["ticket_subprotocol"] = {"connected": True,
                                        "negotiated_subprotocol": ticket_ws.negotiated_subprotocol,
                                        "ready_payload_keys": sorted((ready.get("params", {}).get("payload") or {}).keys()),
                                        "resumed_handshake": (ready.get("params", {}).get("payload") or {}).get("resumed_handshake")}
            await ticket_ws.close()
            # Reuse the same one-use ticket (query form) to confirm rejection.
            try:
                async with websockets.connect(WS_URL + "?ticket=" + ticket,
                                              subprotocols=["hermes-gateway-v1"], open_timeout=8):
                    hs["ticket_reuse"] = {"connected": True}
            except InvalidStatus as e:
                resp = getattr(e, "response", None)
                hs["ticket_reuse"] = {"connected": False, "http_status": getattr(resp, "status_code", None)}
            except Exception as e:
                hs["ticket_reuse"] = {"connected": False, "error": type(e).__name__}
        except Exception as e:
            hs["ticket_subprotocol"] = {"connected": False, "error": type(e).__name__, "detail": str(e)[:200]}
            if ticket_ws:
                await ticket_ws.close()

    # --- Main authenticated connection (loopback token) ---
    ws = ProbeWS(journal, "main", WS_URL + "?token=" + WS_TOKEN, ["hermes-gateway-v1"],
                 approval_policy="once")
    try:
        ready = await ws.connect()
        rp = ready.get("params", {}).get("payload") or {}
        hs["valid_token"] = {
            "connected": True, "negotiated_subprotocol": ws.negotiated_subprotocol,
            "ready_payload_keys": sorted(rp.keys()),
            "ready_selected": {k: sanitize(rp.get(k)) for k in
                               ("change_events", "heartbeat", "replay_epoch", "resumed_handshake",
                                "session_authority", "reply_surface", "skin_etag", "skin_profile")
                               if k in rp},
            "skin_name": (rp.get("skin") or {}).get("name") if isinstance(rp.get("skin"), dict) else None,
        }
        ping = await ws.request("gateway.ping", {})
        hs["gateway_ping"] = sanitize(ping)

        # runtime/capabilities/hello/unknown
        rd = await ws.request("runtime.describe", {})
        caps = await ws.request("client.capabilities", {
            "server_requests": True,
            "client": {"name": "nexus-probe", "version": "m2", "kind": "webapp"}})
        hello = await ws.request("client.hello", {
            "capabilities": {"server_requests": True,
                             "client": {"name": "nexus-probe", "version": "m2", "kind": "webapp"}},
            "watermarks": {}})
        unknown = await ws.request("m2.no_such_method", {})
        summary["runtime"] = {
            "describe": sanitize(rd),
            "client_capabilities": sanitize(caps),
            "client_hello": sanitize(hello),
            "unknown_method": sanitize(unknown),
        }

        # sessions: webui alias, gui, idempotent request_id
        cr_webui = await create_session(ws, "webui", f"m2-probe-webui-1-{run_id}")
        cr_webui_dup = await create_session(ws, "webui", f"m2-probe-webui-1-{run_id}")
        cr_gui = await create_session(ws, "gui", f"m2-probe-gui-1-{run_id}")
        webui_id = (cr_webui.get("result") or {}).get("session_id")
        gui_id = (cr_gui.get("result") or {}).get("session_id")
        dup_id = (cr_webui_dup.get("result") or {}).get("session_id")
        list_live = await ws.request("session.list", {"scope": "live", "limit": 50})
        list_stored = await ws.request("session.list", {"scope": "stored", "limit": 20})
        resume = await ws.request("session.resume", {"session_id": webui_id}) if webui_id else None
        extra_mut = {}
        if webui_id:
            mut_no_fence = await ws.request("session.mutate", {
                "session_id": webui_id, "operation": "sidebar", "payload": {"pinned": True}})
            mut_no_rev = await ws.request("session.mutate", {
                "session_id": webui_id, "request_id": f"m2-mut-norev-{run_id}",
                "operation": "sidebar", "payload": {"pinned": True}})
            mut_ok = await ws.request("session.mutate", {
                "session_id": webui_id, "request_id": f"m2-mut-ok-{run_id}",
                "expected_revision": 0, "expected_generation": 0,
                "operation": "sidebar", "payload": {"pinned": True}})
            webui_epoch = (cr_webui.get("result") or {}).get("replay_epoch")
            since_no_epoch = await ws.request("session.events.since", {
                "session_id": webui_id, "last_sequence": 0})
            since_epoch = await ws.request("session.events.since", {
                "session_id": webui_id, "last_sequence": 0, "replay_epoch": webui_epoch})
            extra_mut = {
                "mutate_no_fence": sanitize(mut_no_fence),
                "mutate_request_id_only": sanitize(mut_no_rev),
                "mutate_with_fence": sanitize(mut_ok),
                "events_since_no_epoch": sanitize(since_no_epoch),
                "events_since_with_epoch": sanitize(since_epoch),
            }
        summary["sessions"] = {
            "create_webui": sanitize(cr_webui),
            "create_webui_duplicate_request_id": sanitize(cr_webui_dup),
            "duplicate_same_session_id": bool(webui_id and dup_id == webui_id),
            "create_gui": sanitize(cr_gui),
            "webui_id": webui_id, "gui_id": gui_id,
            "list_live": sanitize(list_live),
            "list_stored": sanitize(list_stored),
            "resume": sanitize(resume),
            **extra_mut,
        }

        # --- conversation turns for scenarios ---
        scenario_specs = [
            ("normal", "NHK-M2 synthetic normal prompt"),
            ("sse_multi", "NHK-M2 synthetic sse_multi prompt"),
            ("sse_long", "NHK-M2 synthetic sse_long prompt"),
            ("slow", "NHK-M2 synthetic slow prompt"),
            ("tool_call", "NHK-M2 synthetic tool_call prompt: read fixture"),
        ]
        turn_sessions: dict[str, str] = {}
        for scen, prompt in scenario_specs:
            set_mock_scenario(scen)
            cr = await create_session(ws, "webui", f"m2-turn-{scen}-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            if not sid:
                summary["turns"].append({"label": scen, "error": sanitize(cr)})
                continue
            turn_sessions[scen] = sid
            t0 = time.monotonic()
            out = await submit_and_wait(ws, sid, prompt, label=f"turn_{scen}",
                                        timeout=50, wait_after=1.5)
            out["duration_ms"] = int((time.monotonic() - t0) * 1000)
            out["session_create_replay_epoch"] = (cr.get("result") or {}).get("replay_epoch")
            summary["turns"].append(out)

        # --- controls ---
        ctrl = summary["controls"]
        set_mock_scenario("slow", content="NHK-M2 slow synthetic reply for control tests.",
                          first_delay_ms=5000, chunks=20, chunk_delay_ms=300)
        # interrupt
        try:
            cr = await create_session(ws, "webui", f"m2-control-interrupt-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            start = len(ws.events)
            sub = await ws.request("prompt.submit", {"session_id": sid,
                                                      "text": "NHK-M2 synthetic interrupt prompt",
                                                      "submission_id": f"sub-interrupt-1-{run_id}"}, timeout=20)
            try:
                await ws.wait_event(lambda ev: ev_type(ev) == "message.start" and ev_session(ev) == sid, timeout=8)
            except asyncio.TimeoutError:
                pass
            gen = await wait_generation(ws, sid, timeout=8)
            intr = await ws.request("session.interrupt", {"session_id": sid,
                                                           "execution_generation": gen}, timeout=15)
            complete = None
            timed_out = False
            try:
                complete = await ws.wait_event(
                    lambda ev: ev_type(ev) == "message.complete" and ev_session(ev) == sid, timeout=25)
            except asyncio.TimeoutError:
                timed_out = True
            await asyncio.sleep(1.0)
            evs = [e for e in ws.events[start:] if ev_session(e) in ("", sid)]
            ctrl["interrupt"] = {"session_id": sid, "submit": sanitize(sub), "interrupt": sanitize(intr),
                                 "timed_out": timed_out, "events": [ev_summary(e) for e in evs]}
        except Exception as e:
            ctrl["interrupt"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # session.resume while a turn is running (inflight/open_requests/pending snapshot)
        try:
            set_mock_scenario("slow", content="NHK-M2 slow synthetic reply for running-resume test.",
                              first_delay_ms=4000, chunks=20, chunk_delay_ms=250)
            cr = await create_session(ws, "webui", f"m2-control-resume-running-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            start = len(ws.events)
            sub = await ws.request("prompt.submit", {"session_id": sid,
                                                      "text": "NHK-M2 synthetic running-resume prompt",
                                                      "submission_id": f"sub-resume-running-1-{run_id}"}, timeout=20)
            try:
                await ws.wait_event(lambda ev: ev_type(ev) == "message.start" and ev_session(ev) == sid, timeout=8)
            except asyncio.TimeoutError:
                pass
            await asyncio.sleep(0.4)
            rr = await ws.request("session.resume", {"session_id": sid}, timeout=15)
            rres = rr.get("result") or {}
            rgen = rres.get("execution_generation")
            if not isinstance(rgen, int) or rgen <= 0:
                rgen = await wait_generation(ws, sid, timeout=8)
            intr = await ws.request("session.interrupt", {"session_id": sid, "execution_generation": rgen}, timeout=15)
            complete = None
            timed_out = False
            try:
                complete = await ws.wait_event(
                    lambda ev: ev_type(ev) == "message.complete" and ev_session(ev) == sid, timeout=25)
            except asyncio.TimeoutError:
                timed_out = True
            await asyncio.sleep(1.0)
            evs = [e for e in ws.events[start:] if ev_session(e) in ("", sid)]
            ctrl["resume_running"] = {
                "session_id": sid, "submit": sanitize(sub), "resume_response": sanitize(rr),
                "resume_result_keys": sorted(rres.keys()),
                "inflight_present": "inflight" in rres, "running": rres.get("running"),
                "pending": sanitize(rres.get("pending")), "open_requests": sanitize(rres.get("open_requests")),
                "prompts": sanitize(rres.get("prompts")),
                "interrupt": sanitize(intr), "timed_out": timed_out,
                "events": [ev_summary(e) for e in evs],
            }
        except Exception as e:
            ctrl["resume_running"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # steer
        try:
            set_mock_scenario("slow", content="NHK-M2 slow synthetic reply for steer test.",
                              first_delay_ms=2500, chunks=10, chunk_delay_ms=250)
            cr = await create_session(ws, "webui", f"m2-control-steer-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            start = len(ws.events)
            sub = await ws.request("prompt.submit", {"session_id": sid,
                                                      "text": "NHK-M2 synthetic steer prompt",
                                                      "submission_id": f"sub-steer-1-{run_id}"}, timeout=20)
            try:
                await ws.wait_event(lambda ev: ev_type(ev) == "message.start" and ev_session(ev) == sid, timeout=8)
            except asyncio.TimeoutError:
                pass
            gen = await wait_generation(ws, sid, timeout=8)
            steer = await ws.request("session.steer", {"session_id": sid,
                                                        "execution_generation": gen,
                                                        "text": "NHK-M2 synthetic steer correction"}, timeout=15)
            complete = None
            timed_out = False
            try:
                complete = await ws.wait_event(
                    lambda ev: ev_type(ev) == "message.complete" and ev_session(ev) == sid, timeout=25)
            except asyncio.TimeoutError:
                timed_out = True
            await asyncio.sleep(1.0)
            evs = [e for e in ws.events[start:] if ev_session(e) in ("", sid)]
            ctrl["steer"] = {"session_id": sid, "submit": sanitize(sub), "steer": sanitize(steer),
                             "timed_out": timed_out, "events": [ev_summary(e) for e in evs]}
        except Exception as e:
            ctrl["steer"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # queued submit + prompt.cancel
        try:
            set_mock_scenario("slow", content="NHK-M2 slow synthetic reply for cancel test.",
                              first_delay_ms=2500, chunks=8, chunk_delay_ms=250)
            cr = await create_session(ws, "webui", f"m2-control-cancel-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            start = len(ws.events)
            main_sub = await ws.request("prompt.submit", {"session_id": sid,
                                                           "text": "NHK-M2 synthetic cancel main prompt",
                                                           "submission_id": f"sub-cancel-main-1-{run_id}"}, timeout=20)
            await asyncio.sleep(0.5)
            queued_sub = await ws.request("prompt.submit", {"session_id": sid,
                                                             "text": "NHK-M2 synthetic queued prompt",
                                                             "submission_id": f"sub-cancel-queued-1-{run_id}",
                                                             "queued": True}, timeout=20)
            qres = queued_sub.get("result") or {}
            cancel_params = {"session_id": sid}
            for key in ("admission_id", "input_id"):
                if isinstance(qres, dict) and qres.get(key):
                    cancel_params[key] = qres[key]
                    break
            cancel = await ws.request("prompt.cancel", cancel_params, timeout=15)
            try:
                await ws.wait_event(lambda ev: ev_type(ev) == "message.complete" and ev_session(ev) == sid, timeout=25)
            except asyncio.TimeoutError:
                pass
            await asyncio.sleep(1.0)
            evs = [e for e in ws.events[start:] if ev_session(e) in ("", sid)]
            ctrl["prompt_cancel"] = {"session_id": sid, "main_submit": sanitize(main_sub),
                                     "queued_submit": sanitize(queued_sub), "cancel_params": sanitize(cancel_params),
                                     "cancel": sanitize(cancel), "events": [ev_summary(e) for e in evs]}
        except Exception as e:
            ctrl["prompt_cancel"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # prompt.background
        try:
            set_mock_scenario("normal")
            cr = await create_session(ws, "webui", f"m2-control-background-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            start = len(ws.events)
            bg = await ws.request("prompt.background", {"session_id": sid,
                                                         "text": "NHK-M2 synthetic background task"}, timeout=20)
            bg_ev = None
            try:
                bg_ev = await ws.wait_event(lambda ev: ev_type(ev) in ("background.complete", "btw.complete")
                                             and ev_session(ev) in ("", sid), timeout=30)
            except asyncio.TimeoutError:
                pass
            await asyncio.sleep(0.5)
            evs = [e for e in ws.events[start:] if ev_session(e) in ("", sid)]
            ctrl["prompt_background"] = {"session_id": sid, "response": sanitize(bg),
                                         "complete_event": sanitize(bg_ev) if bg_ev else None,
                                         "events": [ev_summary(e) for e in evs]}
        except Exception as e:
            ctrl["prompt_background"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # --- approval (terminal harmless write in test instance) and clarify via mock tool_call ---
        ac = summary["approval_clarify"]
        try:
            # python3 -c is flagged by the scanner; smart approval calls the aux LLM, which is the
            # synthetic mock here (returns non-verdict -> escalate -> approval card). Harmless print.
            set_mock_scenario("normal", tool_call={
                "name": "terminal",
                "arguments": {"command": "python3 -c \"print('NHK-APPROVAL-SYNTHETIC')\""}})
            ws.approval_policy = "once"
            ws.auto_clarify = False
            cr = await create_session(ws, "webui", f"m2-approval-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            before_sr = len(ws.server_requests)
            before_ev = len(ws.events)
            out = await submit_and_wait(ws, sid, "NHK-M2 synthetic approval trigger", label="approval",
                                        timeout=35, wait_after=1.5)
            sr = [r for r in ws.server_requests[before_sr:] if r.get("method") == "approval"]
            ev_approval = [e for e in ws.events[before_ev:] if ev_type(e) == "approval.request"]
            ac["approval"] = {"session_id": sid, "triggered": bool(sr or ev_approval),
                              "server_requests": [sanitize(r) for r in sr],
                              "approval_events": [sanitize(e) for e in ev_approval],
                              "turn": out}
        except Exception as e:
            ac["approval"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        try:
            set_mock_scenario("normal", tool_call={
                "name": "clarify",
                "arguments": {"questions": [{"question": "NHK-M2 synthetic clarify question: choose A or B",
                                             "choices": ["A", "B"]}]}})
            ws.approval_policy = "once"
            ws.auto_clarify = True
            ws.clarify_answer = "A"
            cr = await create_session(ws, "webui", f"m2-clarify-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            before_sr = len(ws.server_requests)
            before_ev = len(ws.events)
            out = await submit_and_wait(ws, sid, "NHK-M2 synthetic clarify trigger", label="clarify",
                                        timeout=35, wait_after=1.5)
            ws.auto_clarify = False
            sr = [r for r in ws.server_requests[before_sr:] if r.get("method") == "clarify"]
            ev_clarify = [e for e in ws.events[before_ev:] if ev_type(e) in ("clarify.request", "clarify.settled")]
            ac["clarify"] = {"session_id": sid, "triggered": bool(sr or ev_clarify),
                             "server_requests": [sanitize(r) for r in sr],
                             "clarify_events": [sanitize(e) for e in ev_clarify],
                             "turn": out}
        except Exception as e:
            ws.auto_clarify = False
            ac["clarify"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # --- stream_abort scenario ---
        try:
            set_mock_scenario("stream_abort")
            cr = await create_session(ws, "webui", f"m2-stream-abort-1-{run_id}")
            sid = (cr.get("result") or {}).get("session_id")
            out = await submit_and_wait(ws, sid, "NHK-M2 synthetic stream_abort prompt", label="stream_abort",
                                        timeout=30, wait_after=1.0)
            summary["replay"]["stream_abort"] = out
        except Exception as e:
            summary["replay"]["stream_abort"] = {"error": type(e).__name__, "detail": str(e)[:300]}

        # --- reconnect + resume + events.since + hello replay ---
        replay = summary["replay"]
        if "normal" in turn_sessions:
            rsid = turn_sessions["normal"]
            normal_turn = next((t for t in summary["turns"] if t.get("label") in ("normal", "turn_normal")), None)
            last_seq = 0
            if normal_turn:
                seqs = [e.get("seq") for e in normal_turn.get("events", []) if isinstance(e.get("seq"), int)]
                if seqs:
                    last_seq = max(seqs)
            normal_epoch = (normal_turn or {}).get("session_create_replay_epoch")
            replay["normal_session_create_epoch"] = normal_epoch
            await ws.close()
            ws2 = ProbeWS(journal, "reconnect", WS_URL + "?token=" + WS_TOKEN, ["hermes-gateway-v1"])
            try:
                ready2 = await ws2.connect()
                rp2 = ready2.get("params", {}).get("payload") or {}
                replay["reconnect_ready"] = sanitize(rp2)
                res2 = await ws2.request("session.resume", {"session_id": rsid})
                replay["resume"] = sanitize(res2)
                res2r = res2.get("result") or {}
                re_epoch = res2r.get("replay_epoch") or normal_epoch
                replay["resume_epoch"] = re_epoch
                since = await ws2.request("session.events.since", {
                    "session_id": rsid, "last_sequence": max(0, last_seq - 2),
                    "last_seen": max(0, last_seq - 2), "replay_epoch": re_epoch})
                replay["events_since"] = sanitize(since)
                hello2 = await ws2.request("client.hello", {
                    "capabilities": {"server_requests": True,
                                     "client": {"name": "nexus-probe", "version": "m2", "kind": "webapp"}},
                    "replay_epoch": rp2.get("replay_epoch"),
                    "watermarks": {rsid: max(0, last_seq - 2)},
                    "session_epochs": {rsid: re_epoch}})
                replay["client_hello_with_watermark"] = sanitize(hello2)
                replay["normal_last_seq"] = last_seq
                # full replay from 0
                since0 = await ws2.request("session.events.since", {
                    "session_id": rsid, "last_sequence": 0, "last_seen": 0, "replay_epoch": re_epoch})
                replay["events_since_zero_summary"] = {
                    "count": since0.get("result", {}).get("count"),
                    "event_types": [ev_type(e) for e in (since0.get("result", {}).get("events") or [])],
                    "keys": sorted((since0.get("result") or {}).keys()),
                    "truncated": since0.get("result", {}).get("truncated"),
                    "snapshot_required": since0.get("result", {}).get("snapshot_required"),
                    "epoch": since0.get("result", {}).get("epoch"),
                }
            finally:
                await ws2.close()
            ws = None

            # --- optional restart/epoch change test ---
            if args.restart:
                try:
                    before_gateway_epoch = hs.get("valid_token", {}).get("ready_selected", {}).get("replay_epoch")
                    summary["epoch_restart"]["before_gateway_replay_epoch"] = before_gateway_epoch
                    summary["epoch_restart"]["before_session_replay_epoch"] = replay.get("resume_epoch") or normal_epoch
                    stop = subprocess.run([str(BASE / "bin" / "stop.sh")], capture_output=True, text=True, timeout=60)
                    start = subprocess.run([str(BASE / "bin" / "start.sh")], capture_output=True, text=True, timeout=120)
                    summary["epoch_restart"]["restart"] = {
                        "stop_rc": stop.returncode, "start_rc": start.returncode,
                        "start_tail": "\n".join((start.stdout or "").splitlines()[-4:]),
                    }
                    # token file persists across restart; re-read in case it rotated.
                    new_token = TOKEN_FILE.read_text(encoding="utf-8").strip()
                    if new_token and new_token not in SECRET_VALUES:
                        SECRET_VALUES.append(new_token)
                    ws3 = ProbeWS(journal, "epoch", WS_URL + "?token=" + new_token, ["hermes-gateway-v1"])
                    try:
                        ready3 = await ws3.connect()
                        p3 = ready3.get("params", {}).get("payload") or {}
                        summary["epoch_restart"]["after_gateway_replay_epoch"] = p3.get("replay_epoch")
                        summary["epoch_restart"]["gateway_epoch_changed"] = (
                            p3.get("replay_epoch") != before_gateway_epoch)
                        res3 = await ws3.request("session.resume", {"session_id": rsid})
                        summary["epoch_restart"]["resume_after_restart"] = sanitize(res3)
                        new_session_epoch = (res3.get("result") or {}).get("replay_epoch")
                        summary["epoch_restart"]["after_session_replay_epoch"] = new_session_epoch
                        summary["epoch_restart"]["session_epoch_changed"] = (
                            new_session_epoch != summary["epoch_restart"]["before_session_replay_epoch"])
                        old_epoch = summary["epoch_restart"]["before_session_replay_epoch"]
                        since3_old = await ws3.request("session.events.since", {
                            "session_id": rsid, "last_sequence": last_seq, "last_seen": last_seq,
                            "replay_epoch": old_epoch})
                        summary["epoch_restart"]["events_since_with_old_epoch"] = sanitize(since3_old)
                        since3_new = await ws3.request("session.events.since", {
                            "session_id": rsid, "last_sequence": last_seq, "last_seen": last_seq,
                            "replay_epoch": new_session_epoch})
                        summary["epoch_restart"]["events_since_with_new_epoch"] = sanitize(since3_new)
                        since3_old0 = await ws3.request("session.events.since", {
                            "session_id": rsid, "last_sequence": 0, "last_seen": 0,
                            "replay_epoch": old_epoch})
                        summary["epoch_restart"]["events_since_old_epoch_zero"] = sanitize(since3_old0)
                        since3_new0 = await ws3.request("session.events.since", {
                            "session_id": rsid, "last_sequence": 0, "last_seen": 0,
                            "replay_epoch": new_session_epoch})
                        summary["epoch_restart"]["events_since_new_epoch_zero"] = sanitize(since3_new0)
                        summary["epoch_restart"]["ready_payload_keys"] = sorted(p3.keys())
                    finally:
                        await ws3.close()
                except Exception as e:
                    summary["epoch_restart"]["error"] = {"type": type(e).__name__, "detail": str(e)[:300]}
    finally:
        try:
            set_mock_scenario("normal")
        except Exception:
            pass
        if ws is not None:
            await ws.close()
        try:
            (BASE / "data" / "approval_canary_synthetic").unlink()
        except FileNotFoundError:
            pass
        journal.close()

    (OUT / ("summary.json" if not args.suffix else f"summary{args.suffix}.json")).write_text(
        json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"wrote {frames_path} frames={journal.n}")
    print(f"wrote {OUT / ('summary.json' if not args.suffix else 'summary' + args.suffix + '.json')}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--restart", action="store_true", help="restart the isolated test instance to test epoch change")
    ap.add_argument("--suffix", default="", help="write frames/summary with a suffix (e.g. -epoch)")
    args = ap.parse_args()
    return asyncio.run(main_async(args))


if __name__ == "__main__":
    raise SystemExit(main())
