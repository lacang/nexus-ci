"""DSH 官方 RPC 适配器测试（不发模型消息，除非显式开启 live）。

运行单测：
    /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_dsh_rpc.py -v

实时联调（会真实创建一个短 DSH 会话并发送短消息）：
    NEXUS_DSH_RPC_LIVE=1 /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_dsh_rpc.py -v
"""
from __future__ import annotations

import asyncio
import os
import sys
import tempfile
import time
import unittest
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from prototype.adapters.dsh_rpc import (  # noqa: E402
    DshFollow,
    DshRpcClient,
    DshRpcError,
    discover_launch_token,
    prompt_content,
    snapshot_cursor,
    translate_follow_frame,
)


class TokenDiscoveryTests(unittest.TestCase):
    def test_uses_last_token_in_log(self):
        with tempfile.TemporaryDirectory() as td:
            log = Path(td) / "dsh-web.log"
            log.write_text("old http://x/?token=OLD_token-1\nnew http://x/?token=NEW_token-2\n", encoding="utf-8")
            self.assertEqual(discover_launch_token(log), "NEW_token-2")

    def test_missing_log_raises_without_leaking(self):
        with self.assertRaises(DshRpcError) as ctx:
            discover_launch_token("/nonexistent/dsh-web.log")
        self.assertIn("launch log unreadable", str(ctx.exception))

    def test_log_without_token_raises(self):
        with tempfile.TemporaryDirectory() as td:
            log = Path(td) / "dsh-web.log"
            log.write_text("dsh web: listening\n", encoding="utf-8")
            with self.assertRaises(DshRpcError) as ctx:
                discover_launch_token(log)
            self.assertIn("launch token not found", str(ctx.exception))


class PromptContentTests(unittest.TestCase):
    def test_text_and_images(self):
        content = prompt_content("你好", [{"data": "AAAA", "mediaType": "image/png", "name": "a.png"}])
        self.assertEqual(content, [
            {"type": "text", "text": "你好"},
            {"type": "image", "mediaType": "image/png", "data": "AAAA", "name": "a.png"},
        ])

    def test_whitespace_text_with_image_only(self):
        content = prompt_content("   ", [{"data": "AAAA", "mediaType": "image/jpeg"}])
        self.assertEqual(content, [{"type": "image", "mediaType": "image/jpeg", "data": "AAAA"}])


class FollowFrameTranslationTests(unittest.TestCase):
    def test_assistant_stream_text_delta_is_real_delta(self):
        value = {
            "type": "assistant-stream",
            "frame": {
                "type": "chunk",
                "attemptId": "attempt-1",
                "revision": 3,
                "index": 7,
                "time": 123,
                "chunk": {"type": "text-delta", "index": 0, "text": "增量"},
            },
        }
        out = translate_follow_frame(value)
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["type"], "delta")
        self.assertEqual(out[0]["text"], "增量")
        self.assertEqual(out[0]["source"], "dsh_rpc.assistant_stream.text_delta")
        self.assertEqual(out[0]["attempt_id"], "attempt-1")
        self.assertEqual(out[0]["index"], 7)

    def test_reasoning_delta_is_not_emitted_as_text(self):
        value = {
            "type": "assistant-stream",
            "frame": {"type": "chunk", "chunk": {"type": "reasoning-delta", "text": "秘密思考"}},
        }
        out = translate_follow_frame(value)
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["type"], "status")
        self.assertNotIn("text", out[0])

    def test_non_text_chunks_are_ignored(self):
        for chunk in (
            {"type": "block-start", "index": 0, "blockType": "text"},
            {"type": "usage", "usage": {}},
            {"type": "finish", "reason": "stop"},
            {"type": "tool-call-delta", "index": 1, "id": "c1", "argumentsDelta": "{}"},
        ):
            value = {"type": "assistant-stream", "frame": {"type": "chunk", "chunk": chunk}}
            self.assertEqual(translate_follow_frame(value), [])

    def test_durable_events_and_tools(self):
        def ev(etype, data, seq=10):
            return {"type": "event", "event": {"type": etype, "seq": seq, "time": 1, "data": data}}

        self.assertEqual(translate_follow_frame(ev("turn/start", {"turn": 2}))[0]["type"], "status")
        tool = translate_follow_frame(ev("tool/call", {"name": "bash", "callId": "c1"}))[0]
        self.assertEqual((tool["type"], tool["phase"], tool["name"]), ("tool", "started", "bash"))
        result = translate_follow_frame(ev("tool/result", {"toolName": "bash", "toolCallId": "c1"}))[0]
        self.assertEqual((result["type"], result["phase"], result["name"]), ("tool", "completed", "bash"))
        msg = translate_follow_frame(ev("assistant/message", {"text": "完成"}))[0]
        self.assertEqual((msg["type"], msg["text"], msg["seq"]), ("assistant_message", "完成", 10))
        end = translate_follow_frame(ev("turn/end", {"turn": 2, "reason": {"kind": "completed"}}))[0]
        self.assertEqual((end["type"], end["reason"], end["turn"]), ("turn_end", "completed", 2))
        todo = translate_follow_frame(ev("todo/write", {"todos": []}))[0]
        self.assertEqual(todo["type"], "status")

    def test_snapshot_and_unknown_frames(self):
        snapshot = {"type": "snapshot", "cursor": 42, "records": [], "hasMore": False}
        self.assertEqual(snapshot_cursor(snapshot), 42)
        self.assertIsNone(snapshot_cursor({"type": "event"}))
        self.assertEqual(translate_follow_frame(snapshot), [])
        self.assertEqual(translate_follow_frame({"type": "event", "event": {"type": "unknown", "data": {}}}), [])


class FakeClient:
    def __init__(self, frames):
        self.frames = list(frames)
        self.sent = []
        self.opened = False
        self.rpc_calls = []
        self.closed = False

    async def open_mux(self):
        self.opened = True

    async def send_ws(self, message):
        self.sent.append(message)
        if message.get("type") == "open":
            self.open_stream_id = message.get("streamId")

    async def recv_ws(self, timeout=None):
        if not self.frames:
            raise DshRpcError("no frames")
        frame = self.frames.pop(0)
        if frame.get("streamId") == "OPEN":
            frame = {**frame, "streamId": getattr(self, "open_stream_id", "")}
        return frame

    async def rpc(self, method, args, timeout=None):
        self.rpc_calls.append((method, args))
        return {"accepted": True}

    async def close(self):
        self.closed = True


class FollowProtocolTests(unittest.TestCase):
    def test_open_sends_official_follow_request_and_reads_snapshot(self):
        fake = FakeClient([
            {"type": "item", "streamId": "ignored", "value": {"type": "snapshot", "cursor": 0}},
            {"type": "item", "streamId": "OPEN", "value": {"type": "snapshot", "cursor": 9}},
        ])

        async def run():
            follow = await DshFollow.open(fake, "sid-1")
            return follow

        follow = asyncio.run(run())
        self.assertTrue(fake.opened)
        self.assertEqual(follow.cursor, 9)
        msg = fake.sent[0]
        self.assertEqual(msg["type"], "open")
        self.assertEqual(msg["endpoint"], "session/follow")
        req = msg["payload"]["args"]["request"]
        self.assertEqual(req["address"], {"kind": "session", "sessionId": "sid-1"})
        self.assertIs(req["activate"], True)
        self.assertIs(req["assistantStream"], True)
        self.assertEqual(req["maxMessages"], 1)

    def test_open_surfaces_stream_error(self):
        fake = FakeClient([
            {"type": "error", "streamId": "x", "error": {"code": "session/not-found", "message": "missing"}},
        ])
        with self.assertRaises(DshRpcError) as ctx:
            asyncio.run(DshFollow.open(fake, "sid-1"))
        self.assertIn("session/not-found", str(ctx.exception))

    def test_prompt_uses_official_session_prompt_shape(self):
        fake = FakeClient([])

        async def run():
            follow = DshFollow(fake, "sid-1", "stream-1", {"type": "snapshot", "cursor": 0})
            return await follow.prompt("req-1", "hi", [{"data": "AAAA", "mediaType": "image/png"}])

        out = asyncio.run(run())
        self.assertEqual(out, {"accepted": True})
        method, args = fake.rpc_calls[0]
        self.assertEqual(method, "session/prompt")
        req = args["request"]
        self.assertEqual(req["requestId"], "req-1")
        self.assertEqual(req["sessionId"], "sid-1")
        self.assertEqual(req["mode"], "queue")
        self.assertEqual(req["content"], [
            {"type": "text", "text": "hi"},
            {"type": "image", "mediaType": "image/png", "data": "AAAA"},
        ])


@unittest.skipUnless(os.environ.get("NEXUS_DSH_RPC_LIVE") == "1", "set NEXUS_DSH_RPC_LIVE=1 for live DSH RPC test")
class DshRpcLiveTests(unittest.TestCase):
    def test_real_follow_stream_emits_real_deltas(self):
        base = os.environ.get("NEXUS_DSH_BASE", "http://127.0.0.1:3080")
        log = os.environ.get("NEXUS_DSH_RPC_LAUNCH_LOG", "/opt/data/cache/dsh-web.log")

        async def run():
            async with DshRpcClient(base, log) as client:
                created = await client.rpc("session/create", {"request": {"cwd": "/opt/data/nexus"}})
                sid = created["sessionId"]
                follow = await DshFollow.open(client, sid)
                started = time.monotonic()
                await follow.prompt(uuid.uuid4().hex, "只回复两个字：收到")
                sequence = []
                deltas = []
                completed = False
                try:
                    async for value in follow.frames(timeout=90):
                        if not isinstance(value, dict):
                            continue
                        if value.get("type") == "event":
                            event = value.get("event") or {}
                            sequence.append(f"event:{event.get('type')}@{event.get('seq')}")
                        elif value.get("type") == "assistant-stream":
                            frame = value.get("frame") or {}
                            if frame.get("type") == "chunk":
                                chunk = frame.get("chunk") or {}
                                sequence.append(f"assistant-stream:chunk:{chunk.get('type')}")
                            else:
                                sequence.append(f"assistant-stream:{frame.get('type')}")
                        for norm in translate_follow_frame(value):
                            if norm.get("type") == "delta":
                                deltas.append(norm.get("text") or "")
                            elif norm.get("type") == "turn_end":
                                completed = True
                        if completed:
                            break
                finally:
                    await follow.close()
                return sid, sequence, deltas, completed, time.monotonic() - started

        sid, sequence, deltas, completed, elapsed = asyncio.run(run())
        print(f"\nLIVE sid={sid} elapsed={elapsed:.2f}s deltas={len(deltas)} text={''.join(deltas)!r}")
        print("sequence=" + ",".join(sequence))
        self.assertTrue(sid)
        self.assertTrue(completed, "turn/end not observed")
        self.assertGreaterEqual(len(deltas), 1, "no assistant-stream text-delta observed")


if __name__ == "__main__":
    unittest.main(verbosity=2)
