#!/usr/bin/env python3
"""DSH 官方 RPC 客户端（Nexus v0.3.1 增量流适配器）。

只使用 DSH 官方 Web/API 协议，不经过 mobile-remote `/m/api`：
1. 鉴权：`GET /connect?token=<launch-token>&interactions=none`
   -> 302 + 绑定当前 Host authority 的签名 API Cookie。
   launch token 由 `dsh web` 启动时打印，当前部署落在 `/opt/data/cache/dsh-web.log`
   （可用 `NEXUS_DSH_RPC_LAUNCH_LOG` 覆盖）。
2. 一元 RPC：`POST /api/<namespace>/<method>`
   body `{"type":"client-request","rpcId":"...","method":"session/prompt","payload":{"args":{"request":{...}}}}`
   响应 `{"type":"server-response","rpcId":"...","result":{"ok":true,"value":...}}`。
3. 流式 RPC：WebSocket `/api/remote.mux`（同一 Cookie 鉴权）
   发送 `{"type":"open","streamId":"...","endpoint":"session/follow","payload":{"args":{"request":{...}}}}`
   Host 返回 `item`（值为 `snapshot` / `event` / `assistant-stream` 帧）、`error`、`end`。
   逐 token 文本来自 `assistant-stream` 帧的 `frame.chunk.type == "text-delta"`。

协议事实来源：DSH 0.2.2-rc.5 安装包
`/opt/data/.dsh_npm/lib/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/`
（`dsh-client-connection`、`dsh-api-gateway`、`dsh-api-session-controller`）。
"""
from __future__ import annotations

import asyncio
import json
import re
import time
import uuid
from pathlib import Path
from typing import Any, AsyncIterator
from urllib.parse import urlsplit

import httpx
from websockets.asyncio.client import connect as ws_connect
from websockets.exceptions import ConnectionClosed

CONNECT_PATH = "/connect"
MUX_PATH = "/api/remote.mux"
FOLLOW_ENDPOINT = "session/follow"
PROMPT_ENDPOINT = "session/prompt"
DEFAULT_LAUNCH_LOG = Path("/opt/data/cache/dsh-web.log")
TOKEN_RE = re.compile(r"[?&]token=([A-Za-z0-9_-]+)")


class DshRpcError(RuntimeError):
    """官方 RPC 握手、调用或流式协议失败（消息不含凭据）。"""


def discover_launch_token(log_path: str | Path = DEFAULT_LAUNCH_LOG) -> str:
    """从 `dsh web` 日志读取最近一次启动 token；不把 token 写进日志/异常。"""
    path = Path(log_path)
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        raise DshRpcError(f"launch log unreadable: {path} ({type(exc).__name__})") from exc
    matches = TOKEN_RE.findall(text)
    if not matches:
        raise DshRpcError(f"launch token not found in {path}")
    return matches[-1]


def prompt_content(text: str, images: list[dict[str, Any]] | None = None) -> list[dict[str, Any]]:
    """把 Nexus 的 text/images 转成官方 session/prompt 的 content parts。"""
    content: list[dict[str, Any]] = []
    if text.strip():
        content.append({"type": "text", "text": text})
    for im in images or []:
        data = im.get("data")
        if not isinstance(data, str) or not data:
            continue
        part: dict[str, Any] = {
            "type": "image",
            "mediaType": str(im.get("mediaType") or "image/png"),
            "data": data,
        }
        name = im.get("name")
        if isinstance(name, str) and name:
            part["name"] = name
        content.append(part)
    return content


def _turn_end_reason(data: Any) -> str:
    if isinstance(data, dict):
        reason = data.get("reason")
        if isinstance(reason, dict):
            return str(reason.get("kind") or reason.get("reason") or "")
        if reason is not None:
            return str(reason)
    return ""


def translate_follow_frame(value: Any) -> list[dict[str, Any]]:
    """把 session/follow 的真实帧归一为 Nexus 可消费的事件。

    - assistant-stream/chunk/text-delta -> {"type":"delta","text":...}
    - assistant-stream/chunk/reasoning-delta -> 仅状态，不泄露思考文本
    - 持久事件 -> status / tool / assistant_message / turn_end
    任何文本 delta 都只来自 DSH 真实 RPC 帧，不做拼造。
    """
    if not isinstance(value, dict):
        return []
    kind = value.get("type")
    if kind == "assistant-stream":
        frame = value.get("frame")
        if not isinstance(frame, dict):
            return []
        ftype = frame.get("type")
        if ftype == "start":
            return [{"type": "status", "stage": "DSH 正在生成", "phase": "assistant_stream_start",
                     "source": "dsh_rpc.assistant_stream"}]
        if ftype == "chunk":
            chunk = frame.get("chunk")
            if not isinstance(chunk, dict):
                return []
            ctype = chunk.get("type")
            if ctype == "text-delta":
                text = chunk.get("text")
                if isinstance(text, str) and text:
                    return [{"type": "delta", "text": text,
                             "source": "dsh_rpc.assistant_stream.text_delta",
                             "attempt_id": frame.get("attemptId"), "index": frame.get("index")}]
                return []
            if ctype == "reasoning-delta":
                text = chunk.get("text")
                if isinstance(text, str) and text:
                    return [{"type": "status", "stage": "DSH 思考中", "phase": "reasoning",
                             "source": "dsh_rpc.assistant_stream.reasoning_delta"}]
                return []
            return []
        if ftype == "end":
            outcome = frame.get("outcome")
            okind = outcome.get("kind") if isinstance(outcome, dict) else None
            if okind == "abandoned":
                return [{"type": "status", "stage": "DSH 生成中断", "phase": "assistant_stream_abandoned",
                         "source": "dsh_rpc.assistant_stream"}]
            return [{"type": "status", "stage": "DSH 回复已生成", "phase": "assistant_stream_end",
                     "source": "dsh_rpc.assistant_stream"}]
        return []
    if kind == "event":
        event = value.get("event")
        if not isinstance(event, dict):
            return []
        etype = event.get("type")
        data = event.get("data") if isinstance(event.get("data"), dict) else {}
        seq = event.get("seq")
        if etype == "turn/start":
            return [{"type": "status", "stage": "DSH 正在执行", "phase": "turn_start",
                     "source": "dsh_rpc.turn_start", "turn": data.get("turn"), "seq": seq}]
        if etype == "turn/end":
            return [{"type": "turn_end", "reason": _turn_end_reason(data),
                     "turn": data.get("turn"), "seq": seq}]
        if etype == "assistant/message":
            text = data.get("text")
            return [{"type": "assistant_message", "text": text if isinstance(text, str) else "",
                     "seq": seq}]
        if etype == "tool/call":
            name = data.get("name") or data.get("toolName") or "工具"
            return [{"type": "tool", "phase": "started", "name": name,
                     "call_id": data.get("callId") or data.get("toolCallId") or data.get("id"),
                     "seq": seq}]
        if etype == "tool/result":
            name = data.get("name") or data.get("toolName") or "工具"
            return [{"type": "tool", "phase": "completed", "name": name,
                     "call_id": data.get("callId") or data.get("toolCallId") or data.get("id"),
                     "seq": seq}]
        if etype == "todo/write":
            return [{"type": "status", "stage": "DSH 更新了任务清单", "phase": "todo_write",
                     "source": "dsh_rpc.todo_write", "seq": seq}]
        return []
    return []


def snapshot_cursor(value: Any) -> int | None:
    """返回 opening snapshot 的 cursor；不是 snapshot 时返回 None。"""
    if isinstance(value, dict) and value.get("type") == "snapshot":
        cursor = value.get("cursor")
        if isinstance(cursor, int) and not isinstance(cursor, bool):
            return cursor
    return None


class DshRpcClient:
    """一次 API Peer 会话：/connect 换 Cookie，随后可发一元 RPC 和开 WS 流。"""

    def __init__(self, base_url: str, launch_log: str | Path = DEFAULT_LAUNCH_LOG, *, timeout: float = 20.0):
        self.base_url = base_url.rstrip("/")
        self.launch_log = Path(launch_log)
        self.timeout = timeout
        self._client: httpx.AsyncClient | None = None
        self._ws: Any = None
        self._cookie = ""

    async def connect(self) -> "DshRpcClient":
        token = discover_launch_token(self.launch_log)
        client = httpx.AsyncClient(
            base_url=self.base_url,
            trust_env=False,
            follow_redirects=False,
            timeout=httpx.Timeout(self.timeout, connect=5.0),
        )
        try:
            response = await client.get(CONNECT_PATH, params={"token": token, "interactions": "none"})
            if response.status_code != 302:
                raise DshRpcError(f"official RPC auth failed: HTTP {response.status_code}")
            cookie = "; ".join(f"{c.name}={c.value}" for c in client.cookies.jar)
            if not cookie:
                raise DshRpcError("official RPC auth failed: no session cookie")
        except Exception:
            await client.aclose()
            raise
        self._client = client
        self._cookie = cookie
        return self

    async def rpc(self, method: str, args: dict[str, Any], *, timeout: float | None = None) -> Any:
        if self._client is None:
            raise DshRpcError("RPC client is not connected")
        body = {
            "type": "client-request",
            "rpcId": uuid.uuid4().hex,
            "method": method,
            "payload": {"args": args},
        }
        response = await self._client.post(
            f"/api/{method}",
            json=body,
            timeout=httpx.Timeout(timeout or self.timeout, connect=5.0),
        )
        if response.status_code != 200:
            raise DshRpcError(f"{method} HTTP {response.status_code}")
        try:
            envelope = response.json()
        except Exception as exc:
            raise DshRpcError(f"{method} returned non-JSON") from exc
        result = envelope.get("result") if isinstance(envelope, dict) else None
        if not isinstance(result, dict):
            raise DshRpcError(f"{method} returned malformed envelope")
        if result.get("ok") is not True:
            error = result.get("error") if isinstance(result.get("error"), dict) else {}
            code = error.get("code") or "unknown"
            message = error.get("message") or "request failed"
            raise DshRpcError(f"{method} failed: {code}: {message}")
        return result.get("value")

    async def open_mux(self) -> None:
        if self._client is None:
            raise DshRpcError("RPC client is not connected")
        if self._ws is not None:
            return
        parsed = urlsplit(self.base_url)
        scheme = "wss" if parsed.scheme == "https" else "ws"
        ws_url = f"{scheme}://{parsed.netloc}{MUX_PATH}"
        try:
            self._ws = await ws_connect(
                ws_url,
                additional_headers={"Cookie": self._cookie},
                proxy=None,
                max_size=None,
                open_timeout=8.0,
                ping_interval=20.0,
                ping_timeout=20.0,
                close_timeout=2.0,
            )
        except Exception as exc:  # noqa: BLE001
            raise DshRpcError(f"remote.mux connect failed: {type(exc).__name__}") from exc

    async def send_ws(self, message: dict[str, Any]) -> None:
        if self._ws is None:
            raise DshRpcError("remote.mux is not open")
        try:
            await self._ws.send(json.dumps(message, ensure_ascii=False))
        except Exception as exc:  # noqa: BLE001
            raise DshRpcError(f"remote.mux send failed: {type(exc).__name__}") from exc

    async def recv_ws(self, timeout: float | None = None) -> dict[str, Any]:
        if self._ws is None:
            raise DshRpcError("remote.mux is not open")
        try:
            raw = await asyncio.wait_for(self._ws.recv(), timeout=timeout)
        except asyncio.TimeoutError:
            raise
        except ConnectionClosed as exc:
            raise DshRpcError(f"remote.mux closed ({exc.code})") from exc
        except Exception as exc:  # noqa: BLE001
            raise DshRpcError(f"remote.mux recv failed: {type(exc).__name__}") from exc
        try:
            frame = json.loads(raw)
        except Exception as exc:
            raise DshRpcError("remote.mux returned non-JSON frame") from exc
        if not isinstance(frame, dict):
            raise DshRpcError("remote.mux returned non-object frame")
        return frame

    async def close(self) -> None:
        ws, self._ws = self._ws, None
        if ws is not None:
            try:
                await ws.close()
            except Exception:
                pass
        client, self._client = self._client, None
        self._cookie = ""
        if client is not None:
            try:
                await client.aclose()
            except Exception:
                pass

    async def __aenter__(self) -> "DshRpcClient":
        return await self.connect()

    async def __aexit__(self, *exc: Any) -> None:
        await self.close()


class DshFollow:
    """已打开并收到 opening snapshot 的 session/follow 流。"""

    def __init__(self, client: DshRpcClient, session_id: str, stream_id: str, snapshot: dict[str, Any]):
        self.client = client
        self.session_id = session_id
        self.stream_id = stream_id
        self.snapshot = snapshot
        self._closed = False

    @property
    def cursor(self) -> int:
        return snapshot_cursor(self.snapshot) or 0

    @classmethod
    async def open(
        cls,
        client: DshRpcClient,
        session_id: str,
        *,
        activate: bool = True,
        assistant_stream: bool = True,
        max_messages: int = 1,
        open_timeout: float = 12.0,
    ) -> "DshFollow":
        await client.open_mux()
        stream_id = uuid.uuid4().hex
        request: dict[str, Any] = {
            "address": {"kind": "session", "sessionId": session_id},
            "maxMessages": max_messages,
        }
        if activate:
            request["activate"] = True
        if assistant_stream:
            request["assistantStream"] = True
        await client.send_ws({
            "type": "open",
            "streamId": stream_id,
            "endpoint": FOLLOW_ENDPOINT,
            "payload": {"args": {"request": request}},
        })
        deadline = time.monotonic() + open_timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise DshRpcError("session/follow opening snapshot timeout")
            frame = await client.recv_ws(timeout=remaining)
            ftype = frame.get("type")
            if ftype == "error":
                error = frame.get("error") if isinstance(frame.get("error"), dict) else {}
                code = error.get("code") or "unknown"
                message = error.get("message") or "stream failed"
                raise DshRpcError(f"session/follow failed: {code}: {message}")
            if ftype == "end":
                raise DshRpcError("session/follow ended before opening snapshot")
            if ftype != "item" or frame.get("streamId") != stream_id:
                continue
            value = frame.get("value")
            cursor = snapshot_cursor(value)
            if cursor is None:
                continue
            return cls(client, session_id, stream_id, value)

    async def prompt(self, request_id: str, text: str, images: list[dict[str, Any]] | None = None) -> Any:
        content = prompt_content(text, images)
        return await self.client.rpc(PROMPT_ENDPOINT, {
            "request": {
                "requestId": request_id,
                "sessionId": self.session_id,
                "mode": "queue",
                "content": content,
            }
        })

    async def recv(self, timeout: float | None = None) -> dict[str, Any]:
        return await self.client.recv_ws(timeout=timeout)

    async def frames(self, *, timeout: float | None = None) -> AsyncIterator[dict[str, Any]]:
        while not self._closed:
            frame = await self.recv(timeout=timeout)
            ftype = frame.get("type")
            if ftype == "error":
                error = frame.get("error") if isinstance(frame.get("error"), dict) else {}
                raise DshRpcError(
                    f"session/follow stream failed: {error.get('code') or 'unknown'}: "
                    f"{error.get('message') or 'stream failed'}"
                )
            if ftype == "end":
                return
            if ftype == "item" and frame.get("streamId") == self.stream_id:
                yield frame.get("value")

    async def close(self) -> None:
        if self._closed:
            return
        self._closed = True
        try:
            await self.client.send_ws({"type": "cancel", "streamId": self.stream_id})
        except Exception:
            pass
        await self.client.close()
