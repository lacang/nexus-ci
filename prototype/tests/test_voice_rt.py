"""voice_rt 全双工语音编排单测（真实运行，无外部网络/模型调用）。

覆盖：
1. barge-in 打断：播放期低能量回声不误触发；高能量连续帧触发打断，取消 TTS/当前轮次，
   不清空已派发工具；工具继续执行完成。
2. 工具解耦：慢工具挂起期间，语音 TTS 正常输出完成；工具可显式取消；异常工具标记 failed。
3. 多会话隔离：A 会话打断/关闭不影响 B 的 TTS 与状态；事件与工具按会话隔离。
4. AEC 降级：服务端 AEC 明确不可用并返回降级策略与原因；降级能量门限生效；事件写回 SQLite。
5. 默认无后端：不伪造回复/ASR，明确上报 unavailable/error；默认鉴权 fail-closed。

运行：
    cd /opt/data/nexus
    /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_voice_rt.py -v
"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import sqlite3
import sys
import tempfile
import unittest
from array import array
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI

HERE = os.path.dirname(os.path.abspath(__file__))
PROTOTYPE = os.path.dirname(HERE)
if PROTOTYPE not in sys.path:
    sys.path.insert(0, PROTOTYPE)

import voice_rt  # noqa: E402
from voice_rt import (  # noqa: E402
    ASR_UNAVAILABLE_REASON,
    DegradedEnergyGateAEC,
    RESPONDER_UNAVAILABLE_REASON,
    SqliteEventSink,
    VoiceRuntime,
    VoiceRuntimeConfig,
    build_router,
    default_auth,
    pcm16_rms,
)


# ---------------------------------------------------------------------------
# 测试替身
# ---------------------------------------------------------------------------
class StaticResponder:
    def __init__(self, mapping=None, default="好的。"):
        self.mapping = dict(mapping or {})
        self.default = default
        self.calls = []

    async def respond(self, text, on_delta, session_id):
        self.calls.append((session_id, text))
        reply = self.mapping.get(text, self.default)
        await on_delta(reply[:2] if reply else "")
        return reply


class ScriptedTTS:
    """按句输出 2 个 chunk；指定句在第一个 chunk 后停在 gate 上便于测试打断。"""

    def __init__(self, slow_sentences=None):
        self.slow = set(slow_sentences or [])
        self.gates = {s: asyncio.Event() for s in self.slow}
        self.started = {s: asyncio.Event() for s in self.slow}
        self.calls = []

    async def synthesize(self, text):
        self.calls.append(text)
        yield b"chunk-1:" + text.encode("utf-8")[:6]
        if text in self.slow:
            self.started[text].set()
            await self.gates[text].wait()
        yield b"chunk-2:" + text.encode("utf-8")[:6]


def pcm_frame(amplitude: int, samples: int = 320) -> bytes:
    arr = array("h", [int(amplitude)] * samples)
    if sys.byteorder != "little":
        arr.byteswap()
    return arr.tobytes()


def b64(raw: bytes) -> str:
    return base64.b64encode(raw).decode("ascii")


async def wait_until(predicate, timeout=3.0, interval=0.01, what="condition"):
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    while True:
        result = predicate()
        if asyncio.iscoroutine(result):
            result = await result
        if result:
            return result
        if loop.time() >= deadline:
            raise AssertionError(f"等待超时：{what}")
        await asyncio.sleep(interval)


class VoiceRTCase(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self._runtimes = []

    def track(self, rt):
        self._runtimes.append(rt)
        return rt

    async def asyncTearDown(self):
        for rt in self._runtimes:
            for sid, s in list(rt.sessions.items()):
                if not s.closed:
                    try:
                        await rt.close_session(sid)
                    except Exception:
                        pass

    @asynccontextmanager
    async def client(self, rt, auth=None):
        app = FastAPI()
        app.include_router(build_router(rt, auth))
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://voice.test") as c:
            yield app, c

    async def create(self, c, metadata=None):
        r = await c.post("/api/voice/session", json={"metadata": metadata or {}})
        self.assertEqual(r.status_code, 201, r.text)
        body = r.json()
        self.assertEqual(body["state"], "idle")
        return body["session_id"]

    async def snapshot(self, c, sid):
        r = await c.get(f"/api/voice/session/{sid}")
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    async def events(self, c, sid, after=0):
        r = await c.get(f"/api/voice/session/{sid}/events", params={"after": after})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()["events"]

    async def tts(self, c, sid, after=0):
        r = await c.get(f"/api/voice/session/{sid}/tts", params={"after": after})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()

    async def tool(self, c, sid, tool_id):
        snap = await self.snapshot(c, sid)
        for t in snap["tools"]:
            if t["tool_id"] == tool_id:
                return t
        return None

    # ------------------------------------------------------------------
    # 1. barge-in 打断 + 工具不中断
    # ------------------------------------------------------------------
    async def test_barge_in_cancels_tts_keeps_tool_running(self):
        handler_gate = asyncio.Event()
        tool_done = []

        async def slow_tool(args):
            await handler_gate.wait()
            tool_done.append(args)
            return {"echo": args.get("q", "")}

        tts = ScriptedTTS(slow_sentences={"第一句话。"})
        responder = StaticResponder(default="第一句话。第二句话。")
        rt = self.track(VoiceRuntime(
            responder=responder,
            tts=tts,
            tool_handlers={"slow": slow_tool},
            config=VoiceRuntimeConfig(),
        ))

        async with self.client(rt) as (_app, c):
            sid = await self.create(c, {"k": "barge"})
            r = await c.post(f"/api/voice/session/{sid}/tools",
                             json={"name": "slow", "arguments": {"q": "voice"}})
            self.assertEqual(r.status_code, 202, r.text)
            tool_id = r.json()["tool_id"]
            self.assertEqual(r.json()["status"], "running")

            r = await c.post(f"/api/voice/session/{sid}/text",
                             json={"text": "第一句话。第二句话。"})
            self.assertEqual(r.status_code, 202, r.text)

            async def speaking_with_chunk():
                snap = await self.snapshot(c, sid)
                evs = await self.events(c, sid)
                return snap["state"] == "speaking" and any(e["type"] == "voice.tts.chunk" for e in evs)

            await wait_until(speaking_with_chunk, what="进入 speaking 并产出首个 TTS chunk")
            await wait_until(lambda: tts.started["第一句话。"].is_set(), what="TTS 停在第一句中途")
            snap = await self.snapshot(c, sid)
            last_seq_before = snap["tts"]["last_seq"]
            self.assertEqual((await self.tool(c, sid, tool_id))["status"], "running")

            # 播放期低能量回声（> vad 0.02, < barge 0.06）：不打断，降级门限抑制
            r = await c.post(f"/api/voice/session/{sid}/audio",
                             json={"pcm_b64": b64(pcm_frame(1000)), "sample_rate": 16000})
            self.assertEqual(r.status_code, 200, r.text)
            body = r.json()
            self.assertFalse(body["barge_in"])
            self.assertTrue(body["barge_in_suppressed"])
            self.assertEqual(body["state"], "speaking")
            self.assertFalse(any(e["type"] == "voice.interrupt" for e in await self.events(c, sid)))

            # 第一帧高能量：未达到连续帧数，不打断
            r = await c.post(f"/api/voice/session/{sid}/audio",
                             json={"pcm_b64": b64(pcm_frame(12000)), "sample_rate": 16000})
            self.assertFalse(r.json()["barge_in"])
            self.assertEqual(r.json()["state"], "speaking")

            # 第二帧高能量：触发 barge-in
            r = await c.post(f"/api/voice/session/{sid}/audio",
                             json={"pcm_b64": b64(pcm_frame(12000)), "sample_rate": 16000})
            self.assertEqual(r.status_code, 200, r.text)
            body = r.json()
            self.assertTrue(body["barge_in"])
            self.assertEqual(body["state"], "listening")
            self.assertTrue(body["speech"])

            evs = await self.events(c, sid)
            interrupts = [e for e in evs if e["type"] == "voice.interrupt"]
            self.assertTrue(interrupts)
            intr = interrupts[-1]["data"]
            self.assertEqual(intr["reason"], "barge_in")
            self.assertIn(tool_id, intr["tools_kept_running"])
            self.assertEqual(intr["tools_cancelled"], [])
            self.assertTrue(any(e["type"] == "voice.barge_in" for e in evs))

            # TTS 队列已清空，打断后不再产生新 chunk
            out = await self.tts(c, sid)
            self.assertEqual(out["chunks"], [])
            self.assertEqual(out["pending_sentences"], 0)
            snap = await self.snapshot(c, sid)
            self.assertEqual(snap["tts"]["last_seq"], last_seq_before)
            self.assertEqual(snap["state"], "listening")

            # 工具不受打断影响，仍在运行并可正常完成
            self.assertEqual((await self.tool(c, sid, tool_id))["status"], "running")
            handler_gate.set()
            await wait_until(lambda: self.tool(c, sid, tool_id), what="工具可查询")
            async def tool_completed():
                t = await self.tool(c, sid, tool_id)
                return t is not None and t["status"] == "completed"
            await wait_until(tool_completed, what="工具在打断后仍完成")
            self.assertEqual(tool_done, [{"q": "voice"}])
            evs = await self.events(c, sid)
            self.assertTrue(any(e["type"] == "voice.task.completed" and e["data"]["tool_id"] == tool_id for e in evs))
            # 打断后仍无 TTS 输出
            self.assertEqual((await self.tts(c, sid))["chunks"], [])
            self.assertEqual((await self.snapshot(c, sid))["tts"]["last_seq"], last_seq_before)

    # ------------------------------------------------------------------
    # 2. 工具执行不阻塞语音 + 工具可取消/失败可见
    # ------------------------------------------------------------------
    async def test_tool_does_not_block_voice_and_is_cancellable(self):
        tool_gate = asyncio.Event()

        async def blocking_tool(args):
            await tool_gate.wait()
            return {"ok": True}

        async def boom_tool(args):
            raise RuntimeError("boom")

        tts = ScriptedTTS()
        responder = StaticResponder(default="第一句。第二句。")
        rt = self.track(VoiceRuntime(
            responder=responder,
            tts=tts,
            tool_handlers={"blocking": blocking_tool, "boom": boom_tool},
        ))

        async with self.client(rt) as (_app, c):
            sid = await self.create(c)
            r = await c.post(f"/api/voice/session/{sid}/tools", json={"name": "blocking"})
            self.assertEqual(r.status_code, 202)
            tool_id = r.json()["tool_id"]

            r = await c.post(f"/api/voice/session/{sid}/text", json={"text": "说点什么"})
            self.assertEqual(r.status_code, 202)

            async def voice_done_while_tool_running():
                snap = await self.snapshot(c, sid)
                out = await self.tts(c, sid)
                t = await self.tool(c, sid, tool_id)
                return (
                    snap["state"] == "listening"
                    and t is not None
                    and t["status"] == "running"
                    and len(out["chunks"]) >= 4
                    and not out["playing"]
                )

            await wait_until(voice_done_while_tool_running, what="慢工具挂起时语音 TTS 已完成")
            evs = await self.events(c, sid)
            types = [e["type"] for e in evs]
            self.assertIn("voice.task.dispatched", types)
            self.assertNotIn("voice.task.completed", types)
            self.assertGreaterEqual(types.count("voice.tts.chunk"), 4)
            self.assertEqual((await self.tool(c, sid, tool_id))["status"], "running")

            # 显式取消工具
            r = await c.post(f"/api/voice/session/{sid}/tools/{tool_id}/cancel")
            self.assertEqual(r.status_code, 200, r.text)
            self.assertEqual(r.json()["tool"]["status"], "cancelled")
            await wait_until(
                lambda: self._has_event(c, sid, "voice.task.cancelled", tool_id),
                what="取消事件写入",
            )
            self.assertFalse(tool_gate.is_set())  # 取消不依赖 handler 返回

            # 异常工具标记 failed，不影响语音会话
            r = await c.post(f"/api/voice/session/{sid}/tools", json={"name": "boom"})
            self.assertEqual(r.status_code, 202)
            boom_id = r.json()["tool_id"]

            async def boom_failed():
                t = await self.tool(c, sid, boom_id)
                return t is not None and t["status"] == "failed"

            await wait_until(boom_failed, what="异常工具 failed")
            t = await self.tool(c, sid, boom_id)
            self.assertIn("boom", t["error"])
            self.assertIn("voice.task.failed", [e["type"] for e in await self.events(c, sid)])
            self.assertEqual((await self.snapshot(c, sid))["state"], "listening")

            # 未注册工具立即 failed，不伪造成功
            r = await c.post(f"/api/voice/session/{sid}/tools", json={"name": "not_registered"})
            self.assertEqual(r.status_code, 202)
            self.assertEqual(r.json()["status"], "failed")
            self.assertIn("未注册", r.json()["error"])

    async def _has_event(self, c, sid, etype, tool_id=None):
        for e in await self.events(c, sid):
            if e["type"] == etype and (tool_id is None or e["data"].get("tool_id") == tool_id):
                return True
        return False

    # ------------------------------------------------------------------
    # 3. 多会话隔离
    # ------------------------------------------------------------------
    async def test_multi_session_isolation(self):
        gate = asyncio.Event()

        async def hold_tool(args):
            await gate.wait()
            return {"ok": True}

        tts = ScriptedTTS(slow_sentences={"A慢句。"})
        responder = StaticResponder(mapping={
            "A慢输入": "A慢句。",
            "B快输入": "B快句。",
            "B第二次": "B再答。",
        })
        rt = self.track(VoiceRuntime(
            responder=responder,
            tts=tts,
            tool_handlers={"hold": hold_tool},
        ))

        async with self.client(rt) as (_app, c):
            a = await self.create(c, {"name": "A"})
            b = await self.create(c, {"name": "B"})
            self.assertNotEqual(a, b)

            r = await c.post(f"/api/voice/session/{a}/tools", json={"name": "hold"})
            tool_a = r.json()["tool_id"]
            self.assertEqual((await self.snapshot(c, b))["tools"], [])

            await c.post(f"/api/voice/session/{a}/text", json={"text": "A慢输入"})
            await wait_until(lambda: tts.started["A慢句。"].is_set(), what="A TTS 停在句中")
            await wait_until(lambda: self._state(c, a, "speaking"), what="A speaking")

            await c.post(f"/api/voice/session/{b}/text", json={"text": "B快输入"})

            async def b_done():
                snap = await self.snapshot(c, b)
                out = await self.tts(c, b)
                return snap["state"] == "listening" and len(out["chunks"]) >= 2 and not out["playing"]

            await wait_until(b_done, what="B 完成 TTS")
            b_chunks_before = len((await self.tts(c, b))["chunks"])
            self.assertGreaterEqual(b_chunks_before, 2)

            # 打断 A 不影响 B
            r = await c.post(f"/api/voice/session/{a}/interrupt", json={"reason": "manual"})
            self.assertEqual(r.status_code, 200)
            self.assertTrue(r.json()["interrupted"])
            self.assertEqual((await self.tts(c, a))["chunks"], [])
            self.assertEqual((await self.tool(c, a, tool_a))["status"], "running")

            b_out = await self.tts(c, b)
            self.assertGreaterEqual(len(b_out["chunks"]), b_chunks_before)
            self.assertEqual((await self.snapshot(c, b))["state"], "listening")
            b_events = await self.events(c, b)
            self.assertTrue(all(e["session_id"] == b for e in b_events))
            self.assertFalse(any(e["type"] == "voice.interrupt" for e in b_events))

            # 关闭 A 不影响 B，A 的工具随会话关闭取消
            r = await c.delete(f"/api/voice/session/{a}")
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["state"], "closed")
            self.assertEqual((await self.snapshot(c, a))["tools"][0]["status"], "cancelled")
            self.assertNotEqual((await self.snapshot(c, b))["state"], "closed")
            self.assertFalse(any(e["type"] == "voice.task.cancelled" for e in await self.events(c, b)))

            # B 仍可继续交互
            await c.post(f"/api/voice/session/{b}/text", json={"text": "B第二次"})
            await wait_until(lambda: self._state(c, b, "listening"), what="B 再次完成")
            self.assertGreaterEqual((await self.tts(c, b))["chunks"][0]["seq"], 1)

            # 已关闭会话拒绝写入；未知会话 404
            r = await c.post(f"/api/voice/session/{a}/text", json={"text": "还在吗"})
            self.assertEqual(r.status_code, 409)
            r = await c.get("/api/voice/session/vs_not_exist")
            self.assertEqual(r.status_code, 404)

    async def _state(self, c, sid, state):
        return (await self.snapshot(c, sid))["state"] == state

    # ------------------------------------------------------------------
    # 4. AEC 降级 + 事件写回 SQLite
    # ------------------------------------------------------------------
    async def test_aec_degraded_and_event_sink_writeback(self):
        tts = ScriptedTTS()
        responder = StaticResponder(default="测试回复。")
        tmpdir = tempfile.mkdtemp(prefix="voice_rt_")
        db_path = os.path.join(tmpdir, "events.db")
        sink = SqliteEventSink(db_path)
        rt = self.track(VoiceRuntime(responder=responder, tts=tts, event_sink=sink))

        async with self.client(rt) as (_app, c):
            r = await c.get("/api/voice/aec")
            self.assertEqual(r.status_code, 200, r.text)
            body = r.json()
            aec = body["aec"]
            self.assertEqual(aec["name"], "degraded_energy_gate")
            self.assertFalse(aec["server_side_aec"])
            self.assertFalse(aec["active"])
            self.assertTrue(aec["degraded"])
            self.assertFalse(aec["verified_acoustic_aec"])
            self.assertTrue(aec["degraded_reason"])
            self.assertIn("degraded_energy_gate", body["vad"]["backend"] + ":" + aec["name"])
            self.assertTrue(body["live_probe"]["degraded_reason"])
            self.assertFalse(body["honesty"]["server_side_aec_implemented"])
            self.assertFalse(body["honesty"]["acoustic_aec_verified"])

            # 降级策略行为：播放期抬高门限；不修改音频（不是真 AEC）
            strat = DegradedEnergyGateAEC(barge_in_threshold=0.06)
            self.assertEqual(strat.barge_in_threshold(0.02, False), 0.02)
            self.assertEqual(strat.barge_in_threshold(0.02, True), 0.06)
            self.assertEqual(strat.process(b"\x01\x02\x03\x04", playback_active=True, sample_rate=16000),
                             b"\x01\x02\x03\x04")

            sid = await self.create(c)
            await c.post(f"/api/voice/session/{sid}/text", json={"text": "测试"})
            await wait_until(lambda: self._state(c, sid, "listening"), what="TTS 完成")
            self.assertGreaterEqual(len((await self.tts(c, sid))["chunks"]), 2)

        con = sqlite3.connect(db_path)
        try:
            cols = [r[1] for r in con.execute("PRAGMA table_info(task_events)").fetchall()]
            self.assertEqual(cols, ["seq", "ts", "type", "agent", "task_id", "data"])
            rows = con.execute(
                "SELECT seq, ts, type, agent, task_id, data FROM task_events ORDER BY seq"
            ).fetchall()
        finally:
            con.close()
        self.assertGreaterEqual(len(rows), 4)
        self.assertTrue(all(r[3] == "voice" for r in rows))
        self.assertTrue(all(r[4] == sid for r in rows))
        types = {r[2] for r in rows}
        self.assertIn("voice.session.created", types)
        self.assertIn("voice.tts.chunk", types)
        self.assertIn("voice.llm.final", types)
        parsed = json.loads(rows[0][5])
        self.assertIn("_voice_seq", parsed)

    # ------------------------------------------------------------------
    # 5. 无真实后端时不伪造 + 默认鉴权 fail-closed
    # ------------------------------------------------------------------
    async def test_no_fake_backends_and_default_auth_fail_closed(self):
        rt = self.track(VoiceRuntime())  # 无 responder / tts / asr
        app = FastAPI()
        app.include_router(build_router(rt, default_auth))
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://voice.test") as c:
            r = await c.post("/api/voice/session", json={})
            self.assertEqual(r.status_code, 401)
            self.assertIn("鉴权", r.json()["detail"])

            app.state.voice_allow_anonymous = True
            r = await c.post("/api/voice/session", json={})
            self.assertEqual(r.status_code, 201)
            sid = r.json()["session_id"]

            await c.post(f"/api/voice/session/{sid}/text", json={"text": "你好"})
            await wait_until(
                lambda: rt.drain_events(sid)["events"] and any(
                    e["type"] == "voice.error" for e in rt.drain_events(sid)["events"]
                ),
                what="responder 缺失事件",
            )
            evs = await self.events(c, sid)
            err = [e for e in evs if e["type"] == "voice.error"][-1]
            self.assertEqual(err["data"]["scope"], "responder")
            self.assertEqual(err["data"]["error"], RESPONDER_UNAVAILABLE_REASON)
            self.assertEqual((await self.snapshot(c, sid))["state"], "listening")
            self.assertEqual((await self.tts(c, sid))["chunks"], [])

            # 音频 VAD：说话帧后静默帧收束 → ASR 不可用明确上报，不伪造转写
            r = await c.post(f"/api/voice/session/{sid}/audio",
                             json={"pcm_b64": b64(pcm_frame(12000)), "sample_rate": 16000})
            self.assertEqual(r.status_code, 200)
            self.assertTrue(r.json()["speech"])
            self.assertTrue(r.json()["collecting"])
            for _ in range(VoiceRuntimeConfig().silence_frames):
                r = await c.post(f"/api/voice/session/{sid}/audio",
                                 json={"pcm_b64": b64(pcm_frame(0)), "sample_rate": 16000})
                self.assertEqual(r.status_code, 200)
            await wait_until(
                lambda: any(e["type"] == "voice.asr.unavailable" for e in rt.drain_events(sid)["events"]),
                what="ASR 不可用事件",
            )
            evs = await self.events(c, sid)
            unavail = [e for e in evs if e["type"] == "voice.asr.unavailable"][-1]
            self.assertEqual(unavail["data"]["reason"], ASR_UNAVAILABLE_REASON)
            self.assertFalse(any(e["type"] == "voice.asr.final" for e in evs))
            self.assertEqual((await self.tts(c, sid))["chunks"], [])
            self.assertEqual((await self.snapshot(c, sid))["state"], "idle")

            # 非法音频/空文本校验
            r = await c.post(f"/api/voice/session/{sid}/audio",
                             json={"pcm_b64": "not-base64!!", "sample_rate": 16000})
            self.assertEqual(r.status_code, 400)
            r = await c.post(f"/api/voice/session/{sid}/text", json={"text": "   "})
            self.assertEqual(r.status_code, 400)

    # ------------------------------------------------------------------
    # 6. 音频能量/VAD/分句辅助
    # ------------------------------------------------------------------
    def test_energy_and_sentence_helpers(self):
        self.assertAlmostEqual(pcm16_rms(pcm_frame(32767)), 1.0, places=3)
        self.assertEqual(pcm16_rms(b""), 0.0)
        self.assertEqual(pcm16_rms(b"\x00"), 0.0)
        self.assertAlmostEqual(pcm16_rms(pcm_frame(1000)), 1000 / 32768, places=3)
        parts = voice_rt.split_sentences("第一句。第二句！第三句？")
        self.assertEqual(parts, ["第一句。", "第二句！", "第三句？"])
        self.assertEqual(voice_rt.split_sentences("   "), [])
        long_text = "甲" * 250 + "。"
        parts = voice_rt.split_sentences(long_text, max_len=120)
        self.assertTrue(all(len(p) <= 120 for p in parts))
        self.assertEqual("".join(parts), long_text)


if __name__ == "__main__":
    unittest.main(verbosity=2)
