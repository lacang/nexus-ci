"""Nexus v0.3.1 全双工语音会话编排（纯编排层）。

设计目标：
- 语音交流（VAD → ASR → LLM → TTS）与工具执行解耦：工具异步执行，不阻塞 TTS 输出，也不与语音共用锁。
- 打断/barge-in：用户说话或显式 interrupt 立即取消当前轮次与 TTS 队列；已派发的工具默认继续执行（可显式取消）。
- 多会话隔离：每个会话独立状态机、事件日志、TTS 队列、工具表与任务，无全局语音锁。
- 回声消除：定义 EchoCancelStrategy 接口；本环境无 WebRTC AEC 库、无 /dev/snd PCM 设备，
  明确降级为 `degraded_energy_gate`（播放期间抬高能量阈值并要求连续帧），不伪称真实 AEC。
- 事件写回：本地事件日志 + 可选 callback / SQLite sink（与 prototype/server.py 的 task_events 同构）。

注意：本模块不修改 server.py；真实 ASR/TTS/LLM 适配器通过构造参数注入。默认未配置，
相关能力会明确上报 unavailable / error，不伪造输出。
"""
from __future__ import annotations

import asyncio
import base64
import binascii
import importlib.util
import inspect
import json
import os
import re
import secrets
import sqlite3
import sys
import time
from array import array
from collections import deque
from dataclasses import dataclass, field
from typing import Any, Awaitable, Callable, Protocol

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field

# ---------------------------------------------------------------------------
# 常量 / 基础
# ---------------------------------------------------------------------------
DEFAULT_SAMPLE_RATE = 16000
MAX_FRAME_BYTES = 1024 * 1024          # 单帧上限 1MB（避免滥用）
MAX_UTTERANCE_BYTES = 960_000          # 约 30s @16k/16bit/mono
MAX_EVENT_LOG = 5000
MAX_TTS_OUT = 500
VALID_STATES = ("idle", "listening", "thinking", "speaking", "closed")

ASR_UNAVAILABLE_REASON = (
    "未注入 ASR 后端：本机 8097 voice_relay 只暴露整链 POST /voice（同步 ASR+LLM+TTS），"
    "宿主机 jarvis-voice-helper /asr 仅监听 127.0.0.1:18510 且需设备令牌，容器内不可直连"
)
TTS_UNAVAILABLE_REASON = (
    "未注入 TTS 后端：本机 voice_relay 的 TTS 与整链绑定，宿主机 jarvis-voice-helper /tts "
    "仅 loopback 可达；本编排层不伪造音频"
)
RESPONDER_UNAVAILABLE_REASON = "未注入 responder：未接入真实 Hermes/LLM 后端，不伪造回复"


def _now_ms() -> int:
    return int(time.time() * 1000)


class VoiceError(Exception):
    """编排层基础异常。"""


class SessionNotFound(VoiceError, LookupError):
    pass


class SessionClosed(VoiceError, RuntimeError):
    pass


class InvalidInput(VoiceError, ValueError):
    pass


# ---------------------------------------------------------------------------
# 可注入后端协议
# ---------------------------------------------------------------------------
class Responder(Protocol):
    async def respond(
        self,
        text: str,
        on_delta: Callable[[str], Awaitable[None]],
        session_id: str,
    ) -> str:
        ...


class TTSBackend(Protocol):
    def synthesize(self, text: str) -> Any:
        """返回 bytes、可 await 的结果，或 async iterator[bytes]。"""
        ...


class ASRBackend(Protocol):
    async def transcribe(self, pcm: bytes, sample_rate: int) -> str:
        ...


ToolHandler = Callable[[dict[str, Any]], Any]


# ---------------------------------------------------------------------------
# VAD / 音频工具
# ---------------------------------------------------------------------------
def pcm16_rms(pcm: bytes) -> float:
    """PCM16LE 归一化 RMS（0..1）。空帧返回 0。"""
    if len(pcm) < 2:
        return 0.0
    usable = len(pcm) - (len(pcm) % 2)
    samples = array("h")
    samples.frombytes(pcm[:usable])
    if sys.byteorder != "little":
        samples.byteswap()
    if not samples:
        return 0.0
    total = 0.0
    for v in samples:
        total += float(v) * float(v)
    rms = (total / len(samples)) ** 0.5
    return min(1.0, rms / 32768.0)


def split_sentences(text: str, max_len: int = 120) -> list[str]:
    """按中文/英文句末标点和换行切句；过长句再按逗号切，避免长回复整段阻塞。"""
    text = (text or "").strip()
    if not text:
        return []
    raw = re.split(r"(?<=[。！？!?；;])|\n+", text)
    out: list[str] = []
    for part in raw:
        part = part.strip()
        if not part:
            continue
        while len(part) > max_len:
            cut = max(part.rfind("，", 0, max_len), part.rfind(",", 0, max_len), part.rfind(" ", 0, max_len))
            if cut <= 0:
                cut = max_len
            out.append(part[: cut + (1 if part[cut: cut + 1] in "，," else 0)].strip())
            part = part[cut + (1 if part[cut: cut + 1] in "，," else 0):].strip()
        if part:
            out.append(part)
    return out


# ---------------------------------------------------------------------------
# 回声消除策略接口 + 真实探测 + 明确降级
# ---------------------------------------------------------------------------
def probe_aec_environment() -> dict[str, Any]:
    """只读探测本容器是否具备服务端 AEC 的前置条件（不执行真实 AEC）。"""
    modules: dict[str, bool] = {}
    for name in ("webrtc_audio_processing", "webrtcvad", "speexdsp"):
        try:
            modules[name] = importlib.util.find_spec(name) is not None
        except Exception:
            modules[name] = False
    snd_entries: list[str] = []
    try:
        snd_entries = sorted(os.listdir("/dev/snd"))
    except OSError:
        pass
    pcm_devices = [e for e in snd_entries if e.startswith("pcm")]
    reasons: list[str] = []
    if not modules.get("webrtc_audio_processing"):
        reasons.append("未安装 webrtc_audio_processing（WebRTC APM AEC）")
    if not pcm_devices:
        reasons.append("无 /dev/snd PCM 采集设备（无真实麦克风/播放参考信号）")
    if not reasons:
        reasons.append("检测到库与设备，但本编排层未接入/未实测真实 AEC 处理链")
    return {
        "modules": modules,
        "vad_backends": modules,
        "snd_entries": snd_entries,
        "pcm_devices": pcm_devices,
        "server_side_aec": False,
        "prerequisites_met": bool(modules.get("webrtc_audio_processing") and pcm_devices),
        "degraded_reason": "；".join(reasons),
        "checked_at": _now_ms(),
    }


class EchoCancelStrategy:
    """AEC 策略接口。子类可接入真实 WebRTC APM；默认实现为明确降级。"""

    name = "base"

    def process(self, pcm: bytes, *, playback_active: bool, sample_rate: int) -> bytes:
        return pcm

    def barge_in_threshold(self, base_threshold: float, playback_active: bool) -> float:
        return base_threshold

    def describe(self) -> dict[str, Any]:
        return {"name": self.name, "server_side_aec": False, "active": False}


class DegradedEnergyGateAEC(EchoCancelStrategy):
    """无真实 AEC 时的降级策略。

    - 不修改音频（不伪称消除回声）。
    - 播放期间抬高端点能量阈值，并要求连续多帧才触发 barge-in，降低 TTS 自触发概率。
    - 真实回声消除由客户端 WebRTC AEC / getUserMedia({echoCancellation:true}) 承担（本次未实测）。
    """

    name = "degraded_energy_gate"

    def __init__(self, probe: dict[str, Any] | None = None, barge_in_threshold: float = 0.06):
        self.probe = probe or probe_aec_environment()
        self._barge_in_threshold = float(barge_in_threshold)

    def process(self, pcm: bytes, *, playback_active: bool, sample_rate: int) -> bytes:
        # 降级：原样返回；阈值策略由 barge_in_threshold 与连续帧计数实现。
        return pcm

    def barge_in_threshold(self, base_threshold: float, playback_active: bool) -> float:
        if playback_active:
            return max(float(base_threshold), self._barge_in_threshold)
        return float(base_threshold)

    def describe(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "server_side_aec": False,
            "active": False,
            "verified_acoustic_aec": False,
            "degraded": True,
            "degraded_reason": self.probe.get("degraded_reason"),
            "fallback": {
                "mode": "energy_gate_with_playback_guard",
                "barge_in_threshold": self._barge_in_threshold,
                "note": "播放期间抬高能量阈值并需连续帧；只降低自触发，不消除回声",
            },
            "probe": self.probe,
            "client_side": {
                "recommended": "客户端 WebRTC AEC / getUserMedia({echoCancellation:true, noiseSuppression:true}) + 客户端 VAD",
                "verified_in_this_env": False,
                "reason": "本环境无音频设备/真机麦克风，不能伪造 AEC 实测",
            },
        }


# ---------------------------------------------------------------------------
# 事件写回 sink（与 server.py task_events 同构）
# ---------------------------------------------------------------------------
class SqliteEventSink:
    """把语音事件写入与 prototype/server.py 相同结构的 task_events 表。

    仅当显式传入路径时启用；不自动写生产事件库。
    """

    def __init__(self, path: str):
        self.path = str(path)
        self._ensure_table()

    def _conn(self) -> sqlite3.Connection:
        con = sqlite3.connect(self.path, timeout=5)
        con.execute("PRAGMA journal_mode=WAL")
        return con

    def _ensure_table(self) -> None:
        con = self._conn()
        try:
            con.execute(
                """CREATE TABLE IF NOT EXISTS task_events (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    ts INTEGER NOT NULL,
                    type TEXT NOT NULL,
                    agent TEXT NOT NULL,
                    task_id TEXT NOT NULL,
                    data TEXT NOT NULL
                )"""
            )
            con.execute("CREATE INDEX IF NOT EXISTS idx_events_ts ON task_events(ts)")
            con.commit()
        finally:
            con.close()

    def __call__(self, ev: dict[str, Any]) -> None:
        data = dict(ev.get("data") or {})
        data["_voice_seq"] = ev.get("seq")
        con = self._conn()
        try:
            con.execute(
                "INSERT INTO task_events(ts,type,agent,task_id,data) VALUES(?,?,?,?,?)",
                (
                    int(ev.get("ts") or _now_ms()),
                    str(ev.get("type") or "voice.event"),
                    "voice",
                    str(ev.get("session_id") or "unknown"),
                    json.dumps(data, ensure_ascii=False, default=str),
                ),
            )
            con.commit()
        finally:
            con.close()


# ---------------------------------------------------------------------------
# 运行时配置 / 数据结构
# ---------------------------------------------------------------------------
@dataclass
class VoiceRuntimeConfig:
    vad_threshold: float = 0.02
    barge_in_threshold: float = 0.06
    min_barge_frames: int = 2
    silence_frames: int = 8
    sample_rate: int = DEFAULT_SAMPLE_RATE
    max_frame_bytes: int = MAX_FRAME_BYTES
    max_utterance_bytes: int = MAX_UTTERANCE_BYTES


@dataclass
class ToolRecord:
    tool_id: str
    name: str
    arguments: dict[str, Any]
    status: str = "running"
    created_at: int = field(default_factory=_now_ms)
    finished_at: int | None = None
    result: Any = None
    error: str | None = None

    def public(self) -> dict[str, Any]:
        return {
            "tool_id": self.tool_id,
            "name": self.name,
            "arguments": self.arguments,
            "status": self.status,
            "created_at": self.created_at,
            "finished_at": self.finished_at,
            "result": self.result,
            "error": self.error,
        }


@dataclass
class VoiceSession:
    id: str
    created_at: int
    metadata: dict[str, Any] = field(default_factory=dict)
    state: str = "idle"
    closed_at: int | None = None
    closed: bool = False
    events: list[dict[str, Any]] = field(default_factory=list)
    event_seq: int = 0
    generation: int = 0
    tts_epoch: int = 0
    tts_seq: int = 0
    tts_sentence_seq: int = 0
    tts_queue: deque[dict[str, Any]] = field(default_factory=deque)
    tts_out: deque[dict[str, Any]] = field(default_factory=deque)
    tts_task: Any = None
    tts_task_generation: int | None = None
    tts_task_epoch: int | None = None
    turn_task: Any = None
    asr_task: Any = None
    tools: dict[str, ToolRecord] = field(default_factory=dict)
    tool_tasks: dict[str, Any] = field(default_factory=dict)
    # VAD 状态（仅本会话私有）
    speech_streak: int = 0
    barge_streak: int = 0
    silence_streak: int = 0
    collecting: bool = False
    utterance_pcm: bytearray = field(default_factory=bytearray)
    last_rms: float = 0.0


def _json_safe(value: Any, limit: int = 1000) -> Any:
    try:
        json.dumps(value, ensure_ascii=False)
        if isinstance(value, str):
            return value[:limit]
        encoded = json.dumps(value, ensure_ascii=False)
        if len(encoded) <= limit:
            return value
        return {"truncated": True, "preview": encoded[:limit]}
    except Exception:
        return {"repr": repr(value)[:limit]}


# ---------------------------------------------------------------------------
# 编排器
# ---------------------------------------------------------------------------
class VoiceRuntime:
    def __init__(
        self,
        *,
        responder: Responder | None = None,
        tts: TTSBackend | None = None,
        asr: ASRBackend | None = None,
        tool_handlers: dict[str, ToolHandler] | None = None,
        config: VoiceRuntimeConfig | None = None,
        aec: EchoCancelStrategy | None = None,
        event_sink: Callable[[dict[str, Any]], Any] | None = None,
        asr_unavailable_reason: str = ASR_UNAVAILABLE_REASON,
        tts_unavailable_reason: str = TTS_UNAVAILABLE_REASON,
        responder_unavailable_reason: str = RESPONDER_UNAVAILABLE_REASON,
    ):
        self.responder = responder
        self.tts = tts
        self.asr = asr
        self.tool_handlers: dict[str, ToolHandler] = dict(tool_handlers or {})
        self.config = config or VoiceRuntimeConfig()
        self.aec: EchoCancelStrategy = aec or DegradedEnergyGateAEC(
            barge_in_threshold=self.config.barge_in_threshold
        )
        self.event_sink = event_sink
        self.asr_unavailable_reason = asr_unavailable_reason
        self.tts_unavailable_reason = tts_unavailable_reason
        self.responder_unavailable_reason = responder_unavailable_reason
        self.sessions: dict[str, VoiceSession] = {}

    # ---- 基础查找 / 事件 ----
    def get(self, session_id: str) -> VoiceSession:
        s = self.sessions.get(session_id)
        if s is None:
            raise SessionNotFound(f"语音会话不存在：{session_id}")
        return s

    def _require_open(self, session_id: str) -> VoiceSession:
        s = self.get(session_id)
        if s.closed:
            raise SessionClosed(f"语音会话已关闭：{session_id}")
        return s

    async def _emit(self, s: VoiceSession, etype: str, data: dict[str, Any] | None = None) -> dict[str, Any]:
        s.event_seq += 1
        ev = {
            "seq": s.event_seq,
            "ts": _now_ms(),
            "type": etype,
            "session_id": s.id,
            "data": data or {},
        }
        s.events.append(ev)
        if len(s.events) > MAX_EVENT_LOG:
            del s.events[: len(s.events) - MAX_EVENT_LOG]
        sink = self.event_sink
        if sink is not None:
            try:
                res = sink(ev)
                if inspect.isawaitable(res):
                    await res
            except Exception as exc:  # sink 失败不阻塞语音主链路
                ev["sink_error"] = f"{type(exc).__name__}: {str(exc)[:160]}"
        return ev

    async def _set_state(self, s: VoiceSession, new_state: str, reason: str = "") -> None:
        if new_state not in VALID_STATES:
            raise InvalidInput(f"非法状态：{new_state}")
        if s.closed and new_state != "closed":
            return
        if s.state == new_state:
            return
        old = s.state
        s.state = new_state
        await self._emit(s, "voice.state.changed", {"from": old, "to": new_state, "reason": reason})

    async def _cancel_task(self, task: Any, timeout: float = 0.5) -> bool:
        if task is None or task.done():
            return False
        task.cancel()
        try:
            done, _pending = await asyncio.wait({task}, timeout=timeout)
            if task in done:
                try:
                    task.exception()
                except (asyncio.CancelledError, Exception):
                    pass
        except Exception:
            pass
        return True

    # ---- 会话生命周期 ----
    async def create_session(self, metadata: dict[str, Any] | None = None) -> dict[str, Any]:
        session_id = "vs_" + secrets.token_hex(8)
        while session_id in self.sessions:
            session_id = "vs_" + secrets.token_hex(8)
        s = VoiceSession(id=session_id, created_at=_now_ms(), metadata=dict(metadata or {}))
        self.sessions[session_id] = s
        await self._emit(s, "voice.session.created", {"state": s.state, "metadata": s.metadata,
                                                      "aec": self.aec.name})
        return self.snapshot(session_id)

    def snapshot(self, session_id: str) -> dict[str, Any]:
        s = self.get(session_id)
        return {
            "session_id": s.id,
            "state": s.state,
            "created_at": s.created_at,
            "closed_at": s.closed_at,
            "metadata": s.metadata,
            "generation": s.generation,
            "tts_epoch": s.tts_epoch,
            "tts": {
                "pending_sentences": len(s.tts_queue),
                "queued_chunks": len(s.tts_out),
                "playing": bool(s.tts_task is not None and not s.tts_task.done()),
                "last_seq": s.tts_seq,
            },
            "tools": [r.public() for r in s.tools.values()],
            "vad": {
                "backend": "energy",
                "collecting": s.collecting,
                "utterance_bytes": len(s.utterance_pcm),
                "last_rms": round(s.last_rms, 4),
                "threshold": self.config.vad_threshold,
                "barge_in_threshold": self.config.barge_in_threshold,
                "min_barge_frames": self.config.min_barge_frames,
                "silence_frames": self.config.silence_frames,
            },
            "aec": self.aec.describe(),
            "event_seq": s.event_seq,
            "features": {
                "server_side_aec": False,
                "asr_configured": self.asr is not None,
                "tts_configured": self.tts is not None,
                "responder_configured": self.responder is not None,
                "tools_registered": sorted(self.tool_handlers),
            },
        }

    async def close_session(self, session_id: str) -> dict[str, Any]:
        s = self.get(session_id)
        if s.closed:
            return self.snapshot(session_id)
        cancelled_tools: list[str] = []
        for rec in list(s.tools.values()):
            if rec.status == "running":
                if await self._cancel_tool(s, rec, reason="session_closed"):
                    cancelled_tools.append(rec.tool_id)
        await self._cancel_task(s.asr_task)
        s.asr_task = None
        s.generation += 1
        s.tts_epoch += 1
        turn_cancelled = await self._cancel_task(s.turn_task)
        s.turn_task = None
        tts_cancelled = await self._cancel_task(s.tts_task)
        s.tts_task = None
        pending_dropped = len(s.tts_queue)
        s.tts_queue.clear()
        s.tts_out.clear()
        s.utterance_pcm.clear()
        s.collecting = False
        s.closed_at = _now_ms()
        s.closed = True
        await self._set_state(s, "closed", reason="session_closed")
        await self._emit(
            s,
            "voice.session.closed",
            {
                "tools_cancelled": cancelled_tools,
                "turn_cancelled": turn_cancelled,
                "tts_cancelled": tts_cancelled,
                "tts_pending_dropped": pending_dropped,
            },
        )
        return self.snapshot(session_id)

    # ---- 事件 / TTS 输出读取 ----
    def drain_events(self, session_id: str, after: int = 0, limit: int = 500) -> dict[str, Any]:
        s = self.get(session_id)
        after = max(0, int(after))
        limit = max(1, min(int(limit), 1000))
        events = [e for e in s.events if e["seq"] > after][:limit]
        next_after = events[-1]["seq"] if events else max(after, s.event_seq)
        return {
            "session_id": s.id,
            "state": s.state,
            "events": events,
            "next_after": next_after,
            "max_seq": s.event_seq,
            "first_seq": s.events[0]["seq"] if s.events else None,
        }

    def drain_tts(self, session_id: str, after: int = 0, limit: int = 200) -> dict[str, Any]:
        s = self.get(session_id)
        after = max(0, int(after))
        limit = max(1, min(int(limit), 500))
        chunks = [c for c in s.tts_out if c["seq"] > after][:limit]
        next_after = chunks[-1]["seq"] if chunks else after
        return {
            "session_id": s.id,
            "state": s.state,
            "epoch": s.tts_epoch,
            "chunks": chunks,
            "next_after": next_after,
            "last_seq": s.tts_seq,
            "pending_sentences": len(s.tts_queue),
            "playing": bool(s.tts_task is not None and not s.tts_task.done()),
        }

    # ---- 打断 / barge-in ----
    async def interrupt(self, session_id: str, reason: str = "manual", cancel_tools: bool = False) -> dict[str, Any]:
        s = self._require_open(session_id)
        had_turn = s.turn_task is not None and not s.turn_task.done()
        had_tts = bool(s.tts_queue) or bool(s.tts_out) or (s.tts_task is not None and not s.tts_task.done())
        had_asr = s.asr_task is not None and not s.asr_task.done()
        pending_before = len(s.tts_queue)
        chunks_before = len(s.tts_out)
        s.generation += 1
        s.tts_epoch += 1
        asr_cancelled = await self._cancel_task(s.asr_task)
        s.asr_task = None
        turn_cancelled = await self._cancel_task(s.turn_task)
        s.turn_task = None
        tts_cancelled = await self._cancel_task(s.tts_task)
        s.tts_task = None
        s.tts_task_generation = None
        s.tts_task_epoch = None
        s.tts_queue.clear()
        s.tts_out.clear()
        tools_cancelled: list[str] = []
        if cancel_tools:
            for rec in list(s.tools.values()):
                if rec.status == "running":
                    if await self._cancel_tool(s, rec, reason=reason):
                        tools_cancelled.append(rec.tool_id)
        if s.state in ("thinking", "speaking", "listening") or had_turn or had_tts or had_asr:
            await self._set_state(s, "listening", reason=f"interrupt:{reason}")
        await self._emit(
            s,
            "voice.interrupt",
            {
                "reason": reason,
                "cancel_tools": cancel_tools,
                "turn_cancelled": turn_cancelled,
                "tts_cancelled": tts_cancelled,
                "asr_cancelled": asr_cancelled,
                "pending_sentences_dropped": pending_before,
                "chunks_dropped": chunks_before,
                "tools_cancelled": tools_cancelled,
                "tools_kept_running": [r.tool_id for r in s.tools.values() if r.status == "running"],
            },
        )
        return {
            "session_id": s.id,
            "state": s.state,
            "interrupted": bool(had_turn or had_tts or had_asr),
            "turn_cancelled": turn_cancelled,
            "tts_cancelled": tts_cancelled,
            "asr_cancelled": asr_cancelled,
            "pending_sentences_dropped": pending_before,
            "chunks_dropped": chunks_before,
            "tools_cancelled": tools_cancelled,
            "tools_kept_running": [r.tool_id for r in s.tools.values() if r.status == "running"],
            "generation": s.generation,
            "tts_epoch": s.tts_epoch,
        }

    # ---- 音频帧 / VAD / barge-in ----
    async def process_audio(self, session_id: str, pcm: bytes, sample_rate: int | None = None) -> dict[str, Any]:
        s = self._require_open(session_id)
        sample_rate = int(sample_rate or self.config.sample_rate)
        if sample_rate <= 0 or sample_rate > 192000:
            raise InvalidInput(f"非法采样率：{sample_rate}")
        if not pcm:
            raise InvalidInput("音频帧为空")
        if len(pcm) % 2:
            raise InvalidInput("PCM16 字节长度必须为偶数")
        if len(pcm) > self.config.max_frame_bytes:
            raise InvalidInput(f"音频帧过大（{len(pcm)}B）")

        playback_active = s.state == "speaking"
        processed = self.aec.process(pcm, playback_active=playback_active, sample_rate=sample_rate)
        rms = pcm16_rms(processed)
        s.last_rms = rms
        speech = rms >= self.config.vad_threshold

        barge_in = False
        suppressed = False
        if playback_active:
            barge_threshold = self.aec.barge_in_threshold(self.config.vad_threshold, True)
            if rms >= barge_threshold:
                s.barge_streak += 1
            else:
                s.barge_streak = 0
                if rms >= self.config.vad_threshold:
                    suppressed = True
            if s.barge_streak >= self.config.min_barge_frames:
                await self.interrupt(session_id, reason="barge_in", cancel_tools=False)
                barge_in = True
                s.barge_streak = 0
                s.speech_streak = 1
                s.silence_streak = 0
                s.collecting = True
                s.utterance_pcm = bytearray(processed[: self.config.max_utterance_bytes])
                await self._emit(s, "voice.vad.speech_start",
                                 {"source": "barge_in", "rms": round(rms, 4)})
                await self._emit(s, "voice.barge_in",
                                 {"rms": round(rms, 4), "threshold": barge_threshold,
                                  "aec": self.aec.name, "min_frames": self.config.min_barge_frames})
                return {
                    "session_id": s.id, "state": s.state, "rms": round(rms, 4),
                    "speech": True, "barge_in": True, "barge_in_suppressed": False,
                    "listening": True, "collecting": True,
                }
            return {
                "session_id": s.id, "state": s.state, "rms": round(rms, 4),
                "speech": speech, "barge_in": False, "barge_in_suppressed": suppressed,
                "listening": s.collecting, "collecting": s.collecting,
            }

        # 非播放态：普通 VAD 收集
        s.barge_streak = 0
        if speech:
            s.speech_streak += 1
            s.silence_streak = 0
            if not s.collecting:
                s.collecting = True
                s.utterance_pcm = bytearray()
                await self._emit(s, "voice.vad.speech_start",
                                 {"source": "energy_vad", "rms": round(rms, 4),
                                  "threshold": self.config.vad_threshold})
                if s.state == "idle":
                    await self._set_state(s, "listening", reason="vad_speech")
            if len(s.utterance_pcm) < self.config.max_utterance_bytes:
                remaining = self.config.max_utterance_bytes - len(s.utterance_pcm)
                s.utterance_pcm.extend(processed[:remaining])
        else:
            s.speech_streak = 0
            if s.collecting:
                s.silence_streak += 1
                if s.silence_streak >= self.config.silence_frames:
                    await self._finalize_utterance(s)
        return {
            "session_id": s.id, "state": s.state, "rms": round(rms, 4),
            "speech": speech, "barge_in": False, "barge_in_suppressed": False,
            "listening": s.collecting, "collecting": s.collecting,
        }

    async def _finalize_utterance(self, s: VoiceSession) -> None:
        pcm = bytes(s.utterance_pcm)
        s.utterance_pcm.clear()
        s.collecting = False
        s.silence_streak = 0
        s.speech_streak = 0
        if not pcm:
            return
        await self._emit(s, "voice.vad.speech_end", {"bytes": len(pcm)})
        if self.asr is None:
            await self._emit(s, "voice.asr.unavailable", {"reason": self.asr_unavailable_reason})
            if s.state == "listening":
                await self._set_state(s, "idle", reason="asr_unavailable")
            return
        await self._cancel_task(s.asr_task)
        s.asr_task = asyncio.create_task(self._run_asr(s, pcm))

    async def _run_asr(self, s: VoiceSession, pcm: bytes) -> None:
        try:
            await self._set_state(s, "thinking", reason="asr_started")
            text = (await self.asr.transcribe(pcm, self.config.sample_rate) or "").strip()
            if s.closed:
                return
            await self._emit(s, "voice.asr.final", {"text": text[:2000], "bytes": len(pcm)})
            if s.closed:
                return
            if not text:
                await self._set_state(s, "listening", reason="asr_empty")
                return
            await self._set_state(s, "listening", reason="asr_done")
            await self.submit_text(s.id, text)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            if not s.closed:
                await self._emit(s, "voice.error", {"scope": "asr", "error": f"{type(exc).__name__}: {str(exc)[:300]}"})
                await self._set_state(s, "listening", reason="asr_failed")

    # ---- 文本输入 / LLM / TTS 队列 ----
    async def submit_text(self, session_id: str, text: str) -> dict[str, Any]:
        s = self._require_open(session_id)
        text = (text or "").strip()
        if not text:
            raise InvalidInput("text 不能为空")
        active = (
            (s.turn_task is not None and not s.turn_task.done())
            or (s.tts_task is not None and not s.tts_task.done())
            or s.state in ("thinking", "speaking")
        )
        if active:
            await self.interrupt(session_id, reason="new_input", cancel_tools=False)
        s.generation += 1
        turn = s.generation
        await self._emit(s, "voice.user.text", {"text": text[:4000], "turn": turn})
        await self._set_state(s, "thinking", reason="text_input")
        s.turn_task = asyncio.create_task(self._run_turn(s, turn, text))
        return {"accepted": True, "session_id": s.id, "turn": turn, "state": s.state, "text": text[:200]}

    async def _run_turn(self, s: VoiceSession, turn: int, text: str) -> None:
        responder = self.responder
        if responder is None:
            await self._emit(s, "voice.error", {"scope": "responder", "error": self.responder_unavailable_reason})
            if turn == s.generation and not s.closed:
                await self._set_state(s, "listening", reason="responder_unavailable")
            return
        deltas: list[str] = []

        async def on_delta(delta: str) -> None:
            if turn != s.generation or s.closed:
                return
            deltas.append(delta)
            await self._emit(s, "voice.llm.delta", {"text": delta, "turn": turn})

        try:
            final = await responder.respond(text, on_delta, s.id)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            if turn == s.generation and not s.closed:
                await self._emit(s, "voice.error", {"scope": "responder",
                                                    "error": f"{type(exc).__name__}: {str(exc)[:300]}"})
                await self._set_state(s, "listening", reason="responder_failed")
            return
        if turn != s.generation or s.closed:
            return
        final = (final or "").strip() or "".join(deltas).strip()
        await self._emit(s, "voice.llm.final", {"text": final[:4000], "turn": turn})
        if not final:
            await self._set_state(s, "listening", reason="empty_reply")
            return
        await self._enqueue_sentences(s, final, generation=turn, epoch=s.tts_epoch, source="turn")

    async def speak(self, session_id: str, text: str, source: str = "manual") -> dict[str, Any]:
        s = self._require_open(session_id)
        text = (text or "").strip()
        if not text:
            raise InvalidInput("text 不能为空")
        if self.tts is None:
            await self._emit(s, "voice.tts.unavailable", {"reason": self.tts_unavailable_reason,
                                                          "text": text[:2000]})
            return {"session_id": s.id, "enqueued": 0, "state": s.state, "tts_available": False}
        n = await self._enqueue_sentences(s, text, generation=s.generation, epoch=s.tts_epoch, source=source)
        return {"session_id": s.id, "enqueued": n, "state": s.state, "tts_available": True}

    async def _enqueue_sentences(
        self,
        s: VoiceSession,
        text: str,
        *,
        generation: int,
        epoch: int,
        source: str,
    ) -> int:
        if self.tts is None:
            await self._emit(s, "voice.tts.unavailable", {"reason": self.tts_unavailable_reason,
                                                          "text": text[:2000]})
            if generation == s.generation and epoch == s.tts_epoch and not s.closed:
                await self._set_state(s, "listening", reason="tts_unavailable")
            return 0
        sentences = split_sentences(text)
        if not sentences:
            return 0
        for sentence in sentences:
            s.tts_sentence_seq += 1
            s.tts_queue.append(
                {
                    "sentence_id": f"s{s.tts_sentence_seq}",
                    "text": sentence,
                    "source": source,
                    "generation": generation,
                    "epoch": epoch,
                }
            )
        existing_alive = s.tts_task is not None and not s.tts_task.done()
        same_epoch = (s.tts_task_generation == generation and s.tts_task_epoch == epoch)
        if existing_alive and not same_epoch:
            await self._cancel_task(s.tts_task)
            existing_alive = False
        await self._set_state(s, "speaking", reason="tts_enqueued")
        if not existing_alive:
            s.tts_task_generation = generation
            s.tts_task_epoch = epoch
            s.tts_task = asyncio.create_task(self._tts_worker(s, generation, epoch))
        return len(sentences)

    async def _tts_chunks(self, text: str):
        out = self.tts.synthesize(text)
        if inspect.isawaitable(out):
            out = await out
        if hasattr(out, "__aiter__"):
            async for chunk in out:
                yield chunk
        elif out:
            yield out

    async def _tts_worker(self, s: VoiceSession, generation: int, epoch: int) -> None:
        try:
            while (
                not s.closed
                and generation == s.generation
                and epoch == s.tts_epoch
                and s.tts_queue
            ):
                item = s.tts_queue.popleft()
                try:
                    async for chunk in self._tts_chunks(item["text"]):
                        if s.closed or generation != s.generation or epoch != s.tts_epoch:
                            return
                        if not chunk:
                            continue
                        s.tts_seq += 1
                        seq = s.tts_seq
                        b64 = base64.b64encode(chunk).decode("ascii")
                        tts_format = getattr(self.tts, "output_format", "unknown")
                        s.tts_out.append(
                            {
                                "seq": seq,
                                "sentence_id": item["sentence_id"],
                                "text": item["text"],
                                "source": item["source"],
                                "audio_b64": b64,
                                "format": tts_format,
                                "bytes": len(chunk),
                                "epoch": epoch,
                                "ts": _now_ms(),
                            }
                        )
                        while len(s.tts_out) > MAX_TTS_OUT:
                            s.tts_out.popleft()
                        await self._emit(
                            s,
                            "voice.tts.chunk",
                            {
                                "seq": seq,
                                "sentence_id": item["sentence_id"],
                                "source": item["source"],
                                "bytes": len(chunk),
                                "epoch": epoch,
                            },
                        )
                except asyncio.CancelledError:
                    raise
                except Exception as exc:
                    if not s.closed and generation == s.generation and epoch == s.tts_epoch:
                        await self._emit(
                            s,
                            "voice.tts.failed",
                            {"sentence_id": item["sentence_id"],
                             "error": f"{type(exc).__name__}: {str(exc)[:300]}"},
                        )
            if (
                not s.closed
                and generation == s.generation
                and epoch == s.tts_epoch
            ):
                if s.turn_task is not None and not s.turn_task.done():
                    await self._set_state(s, "thinking", reason="tts_done_turn_pending")
                else:
                    await self._set_state(s, "listening", reason="tts_done")
        except asyncio.CancelledError:
            raise

    # ---- 工具调用（异步、独立、可取消、不阻塞语音） ----
    async def submit_tool(
        self,
        session_id: str,
        name: str,
        arguments: dict[str, Any] | None = None,
        *,
        handler: ToolHandler | None = None,
    ) -> dict[str, Any]:
        s = self._require_open(session_id)
        name = (name or "").strip()
        if not name:
            raise InvalidInput("工具名不能为空")
        args = dict(arguments or {})
        tool_id = "tool_" + secrets.token_hex(6)
        rec = ToolRecord(tool_id=tool_id, name=name, arguments=args)
        s.tools[tool_id] = rec
        await self._emit(s, "voice.task.dispatched",
                         {"tool_id": tool_id, "name": name, "arguments": args})
        h = handler or self.tool_handlers.get(name)
        if h is None:
            rec.status = "failed"
            rec.error = f"未注册工具处理器：{name}"
            rec.finished_at = _now_ms()
            await self._emit(s, "voice.task.failed",
                             {"tool_id": tool_id, "name": name, "error": rec.error})
            return rec.public()
        s.tool_tasks[tool_id] = asyncio.create_task(self._run_tool(s, rec, h))
        return rec.public()

    async def _run_tool(self, s: VoiceSession, rec: ToolRecord, handler: ToolHandler) -> None:
        try:
            result = handler(rec.arguments)
            if inspect.isawaitable(result):
                result = await result
            if rec.status == "running":
                rec.result = _json_safe(result)
                rec.status = "completed"
                rec.finished_at = _now_ms()
                await self._emit(
                    s,
                    "voice.task.completed",
                    {
                        "tool_id": rec.tool_id,
                        "name": rec.name,
                        "result": rec.result,
                        "duration_ms": rec.finished_at - rec.created_at,
                    },
                )
        except asyncio.CancelledError:
            if rec.status == "running":
                rec.status = "cancelled"
                rec.finished_at = _now_ms()
                await self._emit(s, "voice.task.cancelled",
                                 {"tool_id": rec.tool_id, "name": rec.name, "reason": "cancelled"})
            raise
        except Exception as exc:
            if rec.status == "running":
                rec.status = "failed"
                rec.error = f"{type(exc).__name__}: {str(exc)[:300]}"
                rec.finished_at = _now_ms()
                await self._emit(
                    s,
                    "voice.task.failed",
                    {"tool_id": rec.tool_id, "name": rec.name, "error": rec.error},
                )

    async def _cancel_tool(self, s: VoiceSession, rec: ToolRecord, reason: str) -> bool:
        if rec.status != "running":
            return False
        task = s.tool_tasks.get(rec.tool_id)
        if task is not None and not task.done():
            await self._cancel_task(task)
        if rec.status == "running":  # 任务在启动前被取消（协程体未执行）时补记
            rec.status = "cancelled"
            rec.finished_at = _now_ms()
            await self._emit(s, "voice.task.cancelled",
                             {"tool_id": rec.tool_id, "name": rec.name, "reason": reason})
        return True

    async def cancel_tool(self, session_id: str, tool_id: str) -> dict[str, Any]:
        s = self._require_open(session_id)
        rec = s.tools.get(tool_id)
        if rec is None:
            raise SessionNotFound(f"工具任务不存在：{tool_id}")
        if rec.status == "running":
            await self._cancel_tool(s, rec, reason="manual_cancel")
        return {"session_id": s.id, "tool": rec.public(), "state": s.state}

    # ---- 状态/策略信息 ----
    def aec_status(self) -> dict[str, Any]:
        probe = probe_aec_environment()
        return {
            "aec": self.aec.describe(),
            "live_probe": probe,
            "vad": {"backend": "energy", "threshold": self.config.vad_threshold},
            "honesty": {
                "server_side_aec_implemented": False,
                "acoustic_aec_verified": False,
                "reason": probe.get("degraded_reason"),
            },
        }


# ---------------------------------------------------------------------------
# 全局运行时 / 鉴权 / FastAPI 路由
# ---------------------------------------------------------------------------
_runtime = VoiceRuntime()


def get_runtime() -> VoiceRuntime:
    return _runtime


def configure(**kwargs: Any) -> VoiceRuntime:
    """配置全局运行时；event_db 路径会创建与 server.py 同构的 SQLite 事件 sink。"""
    global _runtime
    if "runtime" in kwargs:
        rt = kwargs.pop("runtime")
        if rt is not None:
            _runtime = rt
    if "event_db" in kwargs:
        path = kwargs.pop("event_db")
        if path:
            _runtime.event_sink = SqliteEventSink(str(path))
    for key, value in kwargs.items():
        if not hasattr(_runtime, key):
            raise TypeError(f"VoiceRuntime 不支持配置项：{key}")
        setattr(_runtime, key, value)
    return _runtime


async def default_auth(request: Request) -> None:
    """默认鉴权：优先注入依赖；若 server 模块已加载则复用其 require_auth；否则 fail-closed。"""
    dep = getattr(request.app.state, "voice_auth_dependency", None)
    if dep is not None:
        result = dep(request)
        if inspect.isawaitable(result):
            await result
        return
    if getattr(request.app.state, "voice_allow_anonymous", False):
        return
    server = sys.modules.get("server")
    req_auth = getattr(server, "require_auth", None)
    if req_auth is not None:
        result = req_auth(request)
        if inspect.isawaitable(result):
            await result
        return
    raise HTTPException(
        status_code=401,
        detail="voice_rt 需要鉴权：由 Nexus 主应用注入 require_auth 或设置 app.state.voice_auth_dependency",
    )


class SessionCreateBody(BaseModel):
    metadata: dict[str, Any] = Field(default_factory=dict)


class AudioFrameBody(BaseModel):
    pcm_b64: str
    sample_rate: int = DEFAULT_SAMPLE_RATE


class TextBody(BaseModel):
    text: str = Field(min_length=1, max_length=4000)


class InterruptBody(BaseModel):
    reason: str = "manual"
    cancel_tools: bool = False


class ToolBody(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    arguments: dict[str, Any] = Field(default_factory=dict)


class SpeakBody(BaseModel):
    text: str = Field(min_length=1, max_length=4000)
    source: str = "manual"


def _http_error(exc: Exception) -> HTTPException:
    if isinstance(exc, HTTPException):
        return exc
    if isinstance(exc, SessionNotFound):
        return HTTPException(status_code=404, detail=str(exc))
    if isinstance(exc, SessionClosed):
        return HTTPException(status_code=409, detail=str(exc))
    if isinstance(exc, InvalidInput):
        return HTTPException(status_code=400, detail=str(exc))
    return HTTPException(status_code=500, detail=f"{type(exc).__name__}: {str(exc)[:200]}")


def _decode_pcm(b64: str) -> bytes:
    try:
        raw = base64.b64decode(b64, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise HTTPException(status_code=400, detail="pcm_b64 不是合法 base64") from exc
    if not raw or len(raw) % 2:
        raise HTTPException(status_code=400, detail="PCM16 数据为空或字节数为奇数")
    return raw


def build_router(
    runtime: "VoiceRuntime | None" = None,
    auth_dependency: Callable[[Request], Any] | None = None,
) -> APIRouter:
    """构建 APIRouter。runtime=None 时绑定全局运行时；auth_dependency=None 表示不附加鉴权（测试/内嵌用）。"""

    def rt() -> VoiceRuntime:
        return runtime if runtime is not None else get_runtime()

    deps = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter(prefix="/api/voice", tags=["voice-rt"], dependencies=deps)

    @router.get("/aec")
    async def api_aec():
        return rt().aec_status()

    @router.post("/session", status_code=201)
    async def api_create(body: SessionCreateBody | None = None):
        try:
            return await rt().create_session(body.metadata if body else None)
        except Exception as exc:
            raise _http_error(exc)

    @router.get("/session/{session_id}")
    async def api_get(session_id: str):
        try:
            return rt().snapshot(session_id)
        except Exception as exc:
            raise _http_error(exc)

    @router.delete("/session/{session_id}")
    async def api_close(session_id: str):
        try:
            return await rt().close_session(session_id)
        except Exception as exc:
            raise _http_error(exc)

    @router.post("/session/{session_id}/audio")
    async def api_audio(session_id: str, body: AudioFrameBody):
        try:
            pcm = _decode_pcm(body.pcm_b64)
            return await rt().process_audio(session_id, pcm, body.sample_rate)
        except Exception as exc:
            raise _http_error(exc)

    @router.post("/session/{session_id}/text", status_code=202)
    async def api_text(session_id: str, body: TextBody):
        try:
            return await rt().submit_text(session_id, body.text)
        except Exception as exc:
            raise _http_error(exc)

    @router.post("/session/{session_id}/interrupt")
    async def api_interrupt(session_id: str, body: InterruptBody):
        try:
            return await rt().interrupt(session_id, body.reason, body.cancel_tools)
        except Exception as exc:
            raise _http_error(exc)

    @router.post("/session/{session_id}/speak", status_code=202)
    async def api_speak(session_id: str, body: SpeakBody):
        try:
            return await rt().speak(session_id, body.text, body.source)
        except Exception as exc:
            raise _http_error(exc)

    @router.post("/session/{session_id}/tools", status_code=202)
    async def api_tool(session_id: str, body: ToolBody):
        try:
            return await rt().submit_tool(session_id, body.name, body.arguments)
        except Exception as exc:
            raise _http_error(exc)

    @router.post("/session/{session_id}/tools/{tool_id}/cancel")
    async def api_tool_cancel(session_id: str, tool_id: str):
        try:
            return await rt().cancel_tool(session_id, tool_id)
        except Exception as exc:
            raise _http_error(exc)

    @router.get("/session/{session_id}/tts")
    async def api_tts(session_id: str, after: int = 0, limit: int = 200):
        try:
            return rt().drain_tts(session_id, after, limit)
        except Exception as exc:
            raise _http_error(exc)

    @router.get("/session/{session_id}/events")
    async def api_events(session_id: str, after: int = 0, limit: int = 500):
        try:
            return rt().drain_events(session_id, after, limit)
        except Exception as exc:
            raise _http_error(exc)

    return router


# 模块级 router：与 server 模块同进程时自动复用 server.require_auth，否则 fail-closed。
router = build_router(None, default_auth)


def register(
    app: Any,
    runtime: VoiceRuntime | None = None,
    auth_dependency: Callable[[Request], Any] | None = default_auth,
    **kwargs: Any,
) -> VoiceRuntime:
    """把语音编排路由挂到已有 FastAPI app；不修改 server.py。"""
    if runtime is not None or kwargs:
        if runtime is not None:
            kwargs["runtime"] = runtime
        configured = configure(**kwargs)
    else:
        configured = get_runtime()
    target = runtime if runtime is not None else configured
    app.include_router(build_router(target, auth_dependency))
    return target
