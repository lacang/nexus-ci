#!/usr/bin/env python3
"""Codex 适配器测试（v0.3.1）。

默认只跑离线单测：用假 app-server 走完整 JSON-RPC/事件流，不发模型请求。
真实往返测试默认跳过，设置 CODEX_LIVE_TEST=1 后通过 SSH 连已实测 Codex 主机：
  CODEX_LIVE_TEST=1 python3 -m unittest prototype/tests/test_codex_adapter.py -v
真实测试只回一句固定文本，使用 read-only + ephemeral，不读凭据值。
"""
from __future__ import annotations

import os
import statistics
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from prototype.adapters.codex_adapter import (  # noqa: E402
    CodexAdapter,
    CodexAdapterError,
    CodexSettings,
    sanitize,
)

FAKE_APP_SERVER = r'''
import json, sys

def send(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()

initialized = False
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    m = json.loads(line)
    method = m.get("method")
    mid = m.get("id")
    if method == "initialized":
        initialized = True
        continue
    if mid is None:
        continue
    if method == "initialize":
        send({"id": mid, "result": {"userAgent": "fake-codex/0.0.1", "codexHome": "/tmp"}})
    elif method == "thread/start":
        if not initialized:
            send({"id": mid, "error": {"code": -32600, "message": "not initialized"}})
            continue
        send({"method": "thread/started", "params": {"thread": {"id": "thr_fake"}}})
        send({"id": mid, "result": {"thread": {
            "id": "thr_fake", "cwd": "/tmp", "ephemeral": True,
            "name": None, "model": "fake-model", "modelProvider": "openai"}}})
    elif method == "thread/name/set":
        send({"id": mid, "result": {}})
    elif method == "thread/list":
        send({"id": mid, "result": {"data": [{
            "id": "thr_fake", "preview": "preview text", "name": "Fake Thread",
            "ephemeral": True, "createdAt": 100, "updatedAt": 200,
            "status": {"type": "idle"}}], "nextCursor": None}})
    elif method == "turn/start":
        send({"method": "turn/started", "params": {
            "threadId": "thr_fake", "turn": {"id": "turn_fake", "status": "inProgress"}}})
        send({"id": mid, "result": {"turn": {"id": "turn_fake", "status": "inProgress"}}})
        send({"method": "item/started", "params": {
            "threadId": "thr_fake", "turnId": "turn_fake",
            "item": {"type": "commandExecution", "id": "cmd1", "command": "echo hi"}}})
        send({"method": "item/completed", "params": {
            "threadId": "thr_fake", "turnId": "turn_fake",
            "item": {"type": "commandExecution", "id": "cmd1", "command": "echo hi"}}})
        send({"method": "item/agentMessage/delta", "params": {
            "threadId": "thr_fake", "turnId": "turn_fake", "itemId": "m1", "delta": "FAKE"}})
        send({"method": "item/agentMessage/delta", "params": {
            "threadId": "thr_fake", "turnId": "turn_fake", "itemId": "m1", "delta": "_OK"}})
        send({"method": "item/completed", "params": {
            "threadId": "thr_fake", "turnId": "turn_fake",
            "item": {"type": "agentMessage", "id": "m1", "text": "FAKE_OK", "phase": "final_answer"}}})
        send({"method": "thread/tokenUsage/updated", "params": {
            "threadId": "thr_fake", "turnId": "turn_fake",
            "tokenUsage": {"total": {"totalTokens": 42, "inputTokens": 40, "outputTokens": 2}}}})
        send({"method": "turn/completed", "params": {
            "threadId": "thr_fake", "turn": {"id": "turn_fake", "status": "completed"}}})
    elif method == "turn/interrupt":
        send({"id": mid, "result": {}})
    else:
        send({"id": mid, "error": {"code": -32601, "message": "unknown method"}})
'''


class CodexAdapterUnit(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="nexus-codex-test-")
        cls.fake_path = Path(cls.tmp.name) / "fake_app_server.py"
        cls.fake_path.write_text(textwrap.dedent(FAKE_APP_SERVER), encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def _adapter(self, **kwargs):
        settings = CodexSettings(
            local_command=[sys.executable, str(self.fake_path)],
            request_timeout=5.0,
            turn_timeout=10.0,
            **kwargs,
        )
        return CodexAdapter(settings)

    def test_health_local_appserver_initializes(self):
        a = self._adapter()
        try:
            h = a.health()
            self.assertEqual(h["status"], "online")
            self.assertIn("fake-codex", h["detail"])
        finally:
            a.close()

    def test_list_sessions_normalized(self):
        a = self._adapter()
        try:
            sessions = a.list_sessions(limit=5)
            self.assertEqual(len(sessions), 1)
            s = sessions[0]
            self.assertEqual(s["id"], "thr_fake")
            self.assertEqual(s["title"], "Fake Thread")
            self.assertEqual(s["agent"], "codex")
            self.assertFalse(s["archived"])
            self.assertEqual(s["cwd"], None)  # fake list row omits cwd
        finally:
            a.close()

    def test_create_and_send_roundtrip_events(self):
        a = self._adapter()
        events = []
        try:
            h = a.health()
            self.assertEqual(h["status"], "online")
            thread = a.create_session("Nexus Test")
            self.assertEqual(thread["id"], "thr_fake")
            self.assertEqual(thread["title"], "Nexus Test")
            self.assertTrue(thread["title_applied"])
            result = a.send_message("thr_fake", "hello", emit=events.append)
            self.assertEqual(result["text"], "FAKE_OK")
            self.assertEqual(result["status"], "completed")
            self.assertEqual(result["terminal_event"], "turn/completed")
            self.assertEqual(result["turn_id"], "turn_fake")
            self.assertEqual(result["usage"]["totalTokens"], 42)
            deltas = [e["text"] for e in events if e.get("type") == "delta"]
            self.assertEqual("".join(deltas), "FAKE_OK")
            tools = [e for e in events if e.get("type") == "tool"]
            self.assertEqual(len(tools), 2)
            self.assertEqual(tools[0]["phase"], "started")
            self.assertEqual(tools[1]["phase"], "completed")
            self.assertEqual(events[-1]["type"], "done")
            self.assertEqual(events[-1]["text"], "FAKE_OK")
        finally:
            a.close()

    def test_empty_message_rejected(self):
        a = self._adapter()
        try:
            with self.assertRaises(ValueError):
                a.send_message("thr_fake", "   ")
        finally:
            a.close()

    def test_sanitize_removes_secret_shapes(self):
        s = sanitize("key ark-abcdef1234567890 mail a@b.co Bearer abcdef")
        self.assertNotIn("ark-abcdef", s)
        self.assertNotIn("a@b.co", s)
        self.assertNotIn("Bearer abcdef", s)


@unittest.skipUnless(
    os.environ.get("CODEX_LIVE_TEST") == "1",
    "set CODEX_LIVE_TEST=1 to run live Codex roundtrip (uses real account quota)",
)
class CodexAdapterLive(unittest.TestCase):
    def test_live_roundtrip_over_vps(self):
        settings = CodexSettings(ephemeral=True, turn_timeout=180.0)
        a = CodexAdapter(settings)
        events = []
        try:
            health = a.health()
            self.assertEqual(health["status"], "online", health)
            self.assertEqual(health["auth"], "chatgpt", health)
            self.assertTrue(health["version"])
            thread = a.create_session("nexus-codex-live-probe")
            self.assertTrue(thread["id"])
            result = a.send_message(
                thread["id"], "Reply with exactly: NEXUS_CODEX_OK", emit=events.append
            )
            self.assertEqual(result["status"], "completed")
            self.assertEqual(result["text"].strip(), "NEXUS_CODEX_OK")
            self.assertIn(result["terminal_event"], ("turn/completed", "thread/status/changed:idle"))
            self.assertTrue(any(e.get("type") == "done" for e in events))
        finally:
            a.close()


if __name__ == "__main__":
    unittest.main(verbosity=2)
