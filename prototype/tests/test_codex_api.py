#!/usr/bin/env python3
"""Codex 独立入口路由测试（离线，注入假 adapter，不连接真实 Codex）。

运行：
  /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_codex_api.py -v
"""
from __future__ import annotations

import asyncio
import json
import os
import stat
import sys
import tempfile
import threading
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import httpx  # noqa: E402
from fastapi import Depends, FastAPI, HTTPException  # noqa: E402

from prototype.adapters.codex_adapter import CodexAdapterError  # noqa: E402
from prototype.codex_api import build_router  # noqa: E402


def parse_sse(text: str) -> list[dict]:
    out: list[dict] = []
    for line in (text or "").splitlines():
        if line.startswith("data:"):
            payload = line[5:].strip()
            if payload:
                out.append(json.loads(payload))
    return out


class FakeAdapter:
    """最小假适配器，覆盖路由用到的全部方法；支持阻塞/停止/失败模式。"""

    def __init__(self) -> None:
        self.health_calls = 0
        self.list_calls: list[int] = []
        self.create_calls: list[str | None] = []
        self.send_calls: list[tuple[str, str]] = []
        self.stop_calls: list[str] = []
        self.close_calls = 0
        self.health_error: Exception | None = None
        self.health_result: dict = {
            "id": "codex",
            "status": "online",
            "version": "codex-cli 0.173.0",
            "auth": "chatgpt",
            "latency_ms": 12,
            "detail": "reachable a@b.com sk-abcdefgh1234",
        }
        self.sessions: list[dict] = [
            {
                "id": "thr_remote_1",
                "title": "Remote a@b.com",
                "live": True,
                "created_at": 1_700_000_000,
                "updated_at": 1_700_000_100,
            }
        ]
        self.create_error: Exception | None = None
        self.create_result: dict | None = None
        self.mode = "success"  # success | fail | fail_no_emit | gated_success | interruptible
        self.entered = threading.Event()
        self.release = threading.Event()
        self.stop_called = threading.Event()

    def health(self) -> dict:
        self.health_calls += 1
        if self.health_error is not None:
            raise self.health_error
        return dict(self.health_result)

    def list_sessions(self, limit: int = 20) -> list[dict]:
        self.list_calls.append(limit)
        return [dict(s) for s in self.sessions[:limit]]

    def create_session(self, title: str | None = None) -> dict:
        self.create_calls.append(title)
        if self.create_error is not None:
            raise self.create_error
        if self.create_result is not None:
            return dict(self.create_result)
        return {
            "id": "thr_created",
            "title": title or "Codex 会话",
            "title_applied": bool(title),
            "agent": "codex",
            "live": True,
        }

    def send_message(self, session_id: str, text: str, emit=None, timeout=None) -> dict:
        self.send_calls.append((session_id, text))
        self.entered.set()
        mode = self.mode
        if mode in ("gated_success", "interruptible"):
            self.release.wait(timeout=5)
        if mode == "interruptible":
            if emit:
                emit({"type": "error", "message": "turn status=interrupted user@example.com"})
            raise CodexAdapterError("turn status=interrupted user@example.com")
        if mode == "fail":
            if emit:
                emit({"type": "tool", "phase": "started", "name": "exec:echo hi"})
                emit({"type": "error", "message": "boom a@b.com sk-abcdefgh1234 Bearer abcdef"})
            raise CodexAdapterError("boom a@b.com sk-abcdefgh1234 Bearer abcdef")
        if mode == "fail_no_emit":
            raise CodexAdapterError("timeout a@b.com sk-abcdefgh1234")
        if emit:
            emit({"type": "tool", "phase": "started", "name": "exec:echo hi"})
            emit({"type": "delta", "text": "NEX"})
            emit({"type": "tool", "phase": "completed", "name": "exec:echo hi"})
            emit({"type": "delta", "text": "US_OK"})
            emit({"type": "done", "text": "NEXUS_OK", "session_id": session_id, "turn_id": "turn_1"})
        return {
            "text": "NEXUS_OK",
            "session_id": session_id,
            "turn_id": "turn_1",
            "status": "completed",
            "terminal_event": "turn/completed",
            "usage": {
                "totalTokens": 42,
                "inputTokens": 40,
                "outputTokens": 2,
                "cachedInputTokens": 10,
            },
        }

    def stop(self, session_id: str) -> dict:
        self.stop_calls.append(session_id)
        self.stop_called.set()
        if self.mode == "interruptible":
            self.release.set()
        return {"ok": True}

    def close(self) -> None:
        self.close_calls += 1


class CodexApiTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="nexus-codex-api-")
        self.fake = FakeAdapter()
        self.emitted: list[tuple[str, str, str, dict]] = []

        async def emit(etype: str, agent: str, task_id: str, data: dict) -> None:
            self.emitted.append((etype, agent, task_id, data))

        self.router = build_router(
            emit_event=emit,
            adapter_factory=lambda: self.fake,
            state_dir=self.tmp.name,
        )
        self.app = FastAPI()
        self.app.include_router(self.router)
        self.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=self.app),
            base_url="http://test",
        )

    async def asyncTearDown(self) -> None:
        await self.client.aclose()
        self.tmp.cleanup()

    async def _send(self, sid: str, text: str):
        r = await self.client.post(f"/api/codex/sessions/{sid}/messages", json={"text": text})
        return r

    async def test_status_online_sanitized_and_cached(self):
        r = await self.client.get("/api/codex/status")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertTrue(data["online"])
        self.assertEqual(data["version"], "codex-cli 0.173.0")
        self.assertEqual(data["auth"], "chatgpt")
        self.assertEqual(data["latency_ms"], 12)
        self.assertEqual(data["source"], "SSH codex app-server")
        self.assertNotIn("a@b.com", data["detail"])
        self.assertNotIn("sk-abcdefgh1234", data["detail"])
        self.assertEqual(self.fake.health_calls, 1)
        # 30s 缓存内第二次不再调用 adapter
        r2 = await self.client.get("/api/codex/status")
        self.assertEqual(r2.status_code, 200)
        self.assertEqual(self.fake.health_calls, 1)

    async def test_status_offline_never_500(self):
        self.fake.health_error = RuntimeError("ssh down user@example.com sk-abcdefgh1234")
        r = await self.client.get("/api/codex/status")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertFalse(data["online"])
        self.assertIsNone(data["version"])
        self.assertEqual(data["source"], "SSH codex app-server")
        self.assertNotIn("user@example.com", data["detail"])
        self.assertNotIn("sk-abcdefgh1234", data["detail"])

    async def test_status_adapter_reports_offline(self):
        self.fake.health_result = {
            "id": "codex",
            "status": "offline",
            "version": None,
            "auth": "unknown",
            "latency_ms": 5,
            "detail": "ssh_timeout",
        }
        r = await self.client.get("/api/codex/status")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertFalse(data["online"])
        self.assertIsNone(data["version"])
        self.assertEqual(data["detail"], "ssh_timeout")

    async def test_sessions_list_sanitized_normalized_and_cached(self):
        r = await self.client.get("/api/codex/sessions?limit=5")
        self.assertEqual(r.status_code, 200)
        sessions = r.json()["sessions"]
        self.assertEqual(len(sessions), 1)
        s = sessions[0]
        self.assertEqual(set(s.keys()), {"id", "title", "live", "created_at", "updated_at"})
        self.assertEqual(s["id"], "thr_remote_1")
        self.assertEqual(s["title"], "Remote <email>")
        self.assertTrue(s["live"])
        self.assertEqual(s["created_at"], 1_700_000_000_000)
        self.assertEqual(s["updated_at"], 1_700_000_100_000)
        # 15s 缓存内不重复调用
        await self.client.get("/api/codex/sessions?limit=5")
        self.assertEqual(self.fake.list_calls, [5])

    async def test_sessions_create_and_transcript_persist(self):
        r = await self.client.post("/api/codex/sessions", json={"title": "我的 Codex"})
        self.assertEqual(r.status_code, 200)
        sess = r.json()["session"]
        self.assertEqual(sess["id"], "thr_created")
        self.assertEqual(sess["title"], "我的 Codex")
        self.assertTrue(sess["live"])
        self.assertIsInstance(sess["created_at"], int)
        self.assertIsInstance(sess["updated_at"], int)
        self.assertEqual(self.fake.create_calls, ["我的 Codex"])

        path = Path(self.tmp.name) / "codex_chats.json"
        self.assertTrue(path.exists())
        mode = stat.S_IMODE(path.stat().st_mode)
        self.assertEqual(mode, 0o600)
        # 临时文件已被原子替换清理
        leftovers = [p.name for p in Path(self.tmp.name).glob(".codex_chats.*.tmp")]
        self.assertEqual(leftovers, [])

        # GET messages 返回本地会话记录，标题来自创建时
        m = await self.client.get("/api/codex/sessions/thr_created/messages")
        self.assertEqual(m.status_code, 200)
        body = m.json()
        self.assertEqual(body["session"]["id"], "thr_created")
        self.assertEqual(body["session"]["title"], "我的 Codex")
        self.assertEqual(body["messages"], [])
        self.assertEqual(body["activities"], [])

        # 新建后 sessions 缓存失效，下次 list 会重新请求
        self.fake.sessions = [
            {
                "id": "thr_created",
                "title": "我的 Codex",
                "live": False,
                "created_at": 1_700_000_200,
                "updated_at": 1_700_000_300,
            }
        ]
        r2 = await self.client.get("/api/codex/sessions?limit=5")
        self.assertEqual(r2.status_code, 200)
        self.assertEqual([x["id"] for x in r2.json()["sessions"]], ["thr_created"])
        self.assertEqual(self.fake.list_calls, [5])

    async def test_sessions_create_default_title_and_error_sanitized(self):
        r = await self.client.post("/api/codex/sessions", json={})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["session"]["title"], "Codex 会话")
        self.fake.create_error = CodexAdapterError("create failed owner@example.com sk-abcdefgh1234")
        r2 = await self.client.post("/api/codex/sessions", json={"title": "x"})
        self.assertEqual(r2.status_code, 502)
        detail = r2.json()["detail"]
        self.assertNotIn("owner@example.com", detail)
        self.assertNotIn("sk-abcdefgh1234", detail)

    async def test_unknown_session_messages_default_title(self):
        r = await self.client.get("/api/codex/sessions/unknown_sid/messages")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(body["session"]["title"], "Codex 会话")
        self.assertEqual(body["messages"], [])
        self.assertEqual(body["activities"], [])

    async def test_messages_success_sse_transcript_and_events(self):
        r = await self._send("thr_new", "只回复：NEXUS_CODEX_OK")
        self.assertEqual(r.status_code, 200)
        self.assertIn("text/event-stream", r.headers.get("content-type", ""))
        events = parse_sse(r.text)
        types = [e["type"] for e in events]
        self.assertEqual(types[0], "status")
        self.assertEqual(types[-1], "done")
        deltas = "".join(e["text"] for e in events if e["type"] == "delta")
        self.assertEqual(deltas, "NEXUS_OK")
        tools = [e for e in events if e["type"] == "tool"]
        self.assertEqual(
            [(t["phase"], t["name"]) for t in tools],
            [("started", "exec:echo hi"), ("completed", "exec:echo hi")],
        )
        done = events[-1]
        self.assertEqual(done["message"]["role"], "assistant")
        self.assertEqual(done["message"]["content"], "NEXUS_OK")
        self.assertEqual(done["usage"], {"input": 40, "output": 2, "total": 42})
        self.assertEqual(done["text"], "NEXUS_OK")
        self.assertEqual(done["session_id"], "thr_new")
        self.assertEqual(sum(1 for e in events if e["type"] == "done"), 1)

        # emit_event：任务创建/阶段/工具/交付/完成，agent=codex，task_id=session id
        etypes = [e[0] for e in self.emitted]
        for required in (
            "task.created",
            "task.stage",
            "task.tool",
            "task.deliverable",
            "task.completed",
        ):
            self.assertIn(required, etypes)
        for etype, agent, task_id, _ in self.emitted:
            self.assertEqual(agent, "codex")
            self.assertEqual(task_id, "thr_new")
        tool_emits = [d for t, _, _, d in self.emitted if t == "task.tool"]
        self.assertEqual(
            [(d["phase"], d["name"]) for d in tool_emits],
            [("started", "exec:echo hi"), ("completed", "exec:echo hi")],
        )
        done_emit = [d for t, _, _, d in self.emitted if t == "task.completed"][0]
        self.assertEqual(done_emit["title"], "只回复：NEXUS_CODEX_OK")

        # transcript 落盘与读取
        path = Path(self.tmp.name) / "codex_chats.json"
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
        raw = json.loads(path.read_text(encoding="utf-8"))
        entry = raw["sessions"]["thr_new"]
        self.assertEqual(
            [m["role"] for m in entry["messages"]],
            ["user", "assistant"],
        )
        self.assertEqual(entry["messages"][0]["content"], "只回复：NEXUS_CODEX_OK")
        self.assertEqual(entry["messages"][1]["content"], "NEXUS_OK")
        self.assertEqual(entry["messages"][1]["usage"], {"input": 40, "output": 2, "total": 42})
        self.assertEqual(len(entry["activities"]), 2)
        self.assertEqual(entry["session"]["title"], "只回复：NEXUS_CODEX_OK")

        g = await self.client.get("/api/codex/sessions/thr_new/messages")
        self.assertEqual(g.status_code, 200)
        view = g.json()
        self.assertEqual(view["session"]["title"], "只回复：NEXUS_CODEX_OK")
        self.assertEqual([m["role"] for m in view["messages"]], ["user", "assistant"])
        self.assertEqual(view["messages"][1]["content"], "NEXUS_OK")
        self.assertEqual(len(view["activities"]), 2)
        self.assertEqual(view["activities"][0]["phase"], "started")

    async def test_messages_failure_sanitized_no_fake_assistant(self):
        self.fake.mode = "fail"
        r = await self._send("thr_fail", "trigger failure")
        self.assertEqual(r.status_code, 200)
        events = parse_sse(r.text)
        errors = [e for e in events if e["type"] == "error"]
        self.assertEqual(len(errors), 1)
        msg = errors[0]["message"]
        self.assertIn("boom", msg)
        for leaked in ("a@b.com", "sk-abcdefgh1234", "Bearer abcdef"):
            self.assertNotIn(leaked, msg)
            self.assertNotIn(leaked, r.text)
        self.assertFalse(any(e["type"] == "done" for e in events))
        # task.failed，且不含凭据/邮箱
        failed = [d for t, _, _, d in self.emitted if t == "task.failed"]
        self.assertEqual(len(failed), 1)
        self.assertNotIn("a@b.com", failed[0]["reason"])
        self.assertNotIn("sk-abcdefgh1234", failed[0]["reason"])
        # transcript 记录用户消息，不伪造 assistant 回复
        g = await self.client.get("/api/codex/sessions/thr_fail/messages")
        view = g.json()
        self.assertEqual([m["role"] for m in view["messages"]], ["user"])
        self.assertEqual(view["messages"][0]["content"], "trigger failure")
        self.assertEqual(len(view["activities"]), 1)

    async def test_messages_failure_without_adapter_error_event(self):
        self.fake.mode = "fail_no_emit"
        r = await self._send("thr_fail2", "x")
        events = parse_sse(r.text)
        errors = [e for e in events if e["type"] == "error"]
        self.assertEqual(len(errors), 1)
        self.assertNotIn("a@b.com", errors[0]["message"])
        self.assertNotIn("sk-abcdefgh1234", errors[0]["message"])
        self.assertFalse(any(e["type"] == "done" for e in events))

    async def test_empty_and_too_long_message_rejected(self):
        r = await self._send("thr_x", "   ")
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "empty")
        r2 = await self._send("thr_x", "a" * 20001)
        self.assertEqual(r2.status_code, 413)
        self.assertEqual(r2.json()["error"], "too_long")

    async def test_busy_returns_409(self):
        self.fake.mode = "gated_success"
        first = asyncio.create_task(self._send("thr_busy", "first"))
        await asyncio.to_thread(self.fake.entered.wait, 3)
        self.assertTrue(self.fake.entered.is_set())
        r = await self.client.post(
            "/api/codex/sessions/thr_busy/messages", json={"text": "second"}
        )
        self.assertEqual(r.status_code, 409)
        self.assertEqual(r.json(), {"error": "busy"})
        self.fake.release.set()
        r1 = await first
        self.assertEqual(r1.status_code, 200)
        events = parse_sse(r1.text)
        self.assertEqual(events[-1]["type"], "done")
        # 结束后可以再次发
        self.fake.mode = "success"
        r3 = await self._send("thr_busy", "third")
        self.assertEqual(r3.status_code, 200)
        self.assertEqual(parse_sse(r3.text)[-1]["type"], "done")

    async def test_stop_interrupts_active_turn_and_records_cancelled(self):
        self.fake.mode = "interruptible"
        first = asyncio.create_task(self._send("thr_stop", "please stop"))
        await asyncio.to_thread(self.fake.entered.wait, 3)
        r = await self.client.post("/api/codex/sessions/thr_stop/stop", json={})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"ok": True})
        self.assertEqual(self.fake.stop_calls, ["thr_stop"])
        r1 = await first
        self.assertEqual(r1.status_code, 200)
        events = parse_sse(r1.text)
        errors = [e for e in events if e["type"] == "error"]
        self.assertEqual(len(errors), 1)
        self.assertNotIn("user@example.com", errors[0]["message"])
        self.assertFalse(any(e["type"] == "done" for e in events))
        cancelled = [d for t, _, _, d in self.emitted if t == "task.cancelled"]
        self.assertEqual(len(cancelled), 1)
        self.assertEqual(cancelled[0]["reason"], "user_requested_stop")
        # 停止后 active 已清理，GET 可用
        g = await self.client.get("/api/codex/sessions/thr_stop/messages")
        self.assertEqual(g.status_code, 200)
        self.assertEqual([m["role"] for m in g.json()["messages"]], ["user"])

    async def test_stop_without_active_returns_409(self):
        r = await self.client.post("/api/codex/sessions/thr_none/stop", json={})
        self.assertEqual(r.status_code, 409)
        self.assertFalse(r.json()["ok"])
        self.assertEqual(self.fake.stop_calls, [])

    async def test_auth_dependency_enforced(self):
        async def deny():
            raise HTTPException(status_code=401, detail="未登录或登录已过期")

        app = FastAPI()
        app.include_router(
            build_router(
                auth_dependency=deny,
                adapter_factory=lambda: self.fake,
                state_dir=self.tmp.name,
            )
        )
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            for method, path in (
                ("GET", "/api/codex/status"),
                ("GET", "/api/codex/sessions"),
                ("POST", "/api/codex/sessions"),
                ("GET", "/api/codex/sessions/x/messages"),
                ("POST", "/api/codex/sessions/x/messages"),
                ("POST", "/api/codex/sessions/x/stop"),
            ):
                r = await client.request(method, path, json={})
                self.assertEqual(r.status_code, 401, f"{method} {path}")

    async def test_transcript_corrupt_file_does_not_500(self):
        path = Path(self.tmp.name) / "codex_chats.json"
        path.write_text("{not-json", encoding="utf-8")
        g = await self.client.get("/api/codex/sessions/whatever/messages")
        self.assertEqual(g.status_code, 200)
        self.assertEqual(g.json()["session"]["title"], "Codex 会话")


if __name__ == "__main__":
    unittest.main(verbosity=2)
