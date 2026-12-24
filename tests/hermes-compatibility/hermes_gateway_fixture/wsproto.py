"""Minimal RFC 6455 WebSocket transport (server side + tiny test client).

Stdlib only: no external packages are required to run the fixture or its selftest.
The implementation intentionally covers only what an NDJSON JSON-RPC endpoint needs:

* HTTP/1.1 upgrade handshake, ``Sec-WebSocket-Protocol`` negotiation;
* text frames (fragmented or whole), ping/pong, close with a code + reason;
* masked client frames, unmasked server frames;
* a small :class:`WebSocketClient` used by the reference client and the selftest.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import json
import os
import struct
from dataclasses import dataclass
from typing import Any

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
MAX_FRAME_BYTES = 16 * 1024 * 1024

OP_CONT = 0x0
OP_TEXT = 0x1
OP_BINARY = 0x2
OP_CLOSE = 0x8
OP_PING = 0x9
OP_PONG = 0xA

_REASON_PHRASES = {
    101: "Switching Protocols",
    200: "OK",
    400: "Bad Request",
    401: "Unauthorized",
    404: "Not Found",
    405: "Method Not Allowed",
    409: "Conflict",
    413: "Payload Too Large",
    415: "Unsupported Media Type",
    500: "Internal Server Error",
    503: "Service Unavailable",
}


class WebSocketClosed(Exception):
    """The peer closed the connection (or the TCP stream ended)."""

    def __init__(self, code: int = 1006, reason: str = "") -> None:
        super().__init__("websocket closed: code=%s reason=%r" % (code, reason))
        self.code = code
        self.reason = reason


class WebSocketProtocolError(Exception):
    """A malformed frame or handshake."""


@dataclass
class HttpRequest:
    method: str
    target: str
    version: str
    headers: dict[str, str]


def build_accept(key: str) -> str:
    digest = hashlib.sha1((key + WS_GUID).encode("ascii")).digest()
    return base64.b64encode(digest).decode("ascii")


def parse_query(target: str) -> tuple[str, dict[str, str]]:
    """Split ``/path?query`` into (path, query dict). Last value wins."""
    if "?" in target:
        path, _, query = target.partition("?")
    else:
        path, query = target, ""
    result: dict[str, str] = {}
    for part in query.split("&"):
        if not part:
            continue
        key, _, value = part.partition("=")
        from urllib.parse import unquote_plus

        result[unquote_plus(key)] = unquote_plus(value)
    return path, result


async def read_http_request(
    reader: asyncio.StreamReader, *, max_header_lines: int = 100
) -> HttpRequest | None:
    """Read the request line and headers. Returns None on a clean EOF."""
    try:
        line = await asyncio.wait_for(reader.readline(), timeout=15)
    except (asyncio.TimeoutError, ConnectionError):
        return None
    if not line:
        return None
    text = line.decode("latin-1").strip()
    parts = text.split(" ")
    if len(parts) < 3:
        raise WebSocketProtocolError("malformed request line: %r" % text[:100])
    method, target, version = parts[0], parts[1], parts[2]
    headers: dict[str, str] = {}
    for _ in range(max_header_lines):
        raw = await asyncio.wait_for(reader.readline(), timeout=15)
        if not raw or raw in (b"\r\n", b"\n"):
            break
        decoded = raw.decode("latin-1").rstrip("\r\n")
        key, sep, value = decoded.partition(":")
        if not sep:
            continue
        headers[key.strip().lower()] = value.strip()
    else:
        raise WebSocketProtocolError("too many header lines")
    return HttpRequest(method=method, target=target, version=version, headers=headers)


async def read_http_body(
    reader: asyncio.StreamReader, headers: dict[str, str], *, limit: int = 8 * 1024 * 1024
) -> bytes:
    raw_length = headers.get("content-length", "").strip()
    if not raw_length:
        return b""
    try:
        length = int(raw_length)
    except ValueError:
        raise WebSocketProtocolError("bad content-length")
    if length < 0 or length > limit:
        raise WebSocketProtocolError("content-length out of range")
    if length == 0:
        return b""
    return await asyncio.wait_for(reader.readexactly(length), timeout=30)


def encode_frame(opcode: int, payload: bytes, *, mask: bool = False) -> bytes:
    first = 0x80 | (opcode & 0x0F)
    length = len(payload)
    mask_bit = 0x80 if mask else 0
    if length < 126:
        header = struct.pack("!BB", first, mask_bit | length)
    elif length < 65536:
        header = struct.pack("!BBH", first, mask_bit | 126, length)
    else:
        header = struct.pack("!BBQ", first, mask_bit | 127, length)
    if not mask:
        return header + payload
    key = os.urandom(4)
    masked = bytes(byte ^ key[i % 4] for i, byte in enumerate(payload))
    return header + key + masked


class WebSocket:
    """Server-side accepted WebSocket."""

    def __init__(
        self,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
        *,
        path: str = "/api/ws",
        query: dict[str, str] | None = None,
        headers: dict[str, str] | None = None,
        subprotocol: str | None = None,
        offered_subprotocols: list[str] | None = None,
        peer: str = "",
    ) -> None:
        self.reader = reader
        self.writer = writer
        self.path = path
        self.query = query or {}
        self.headers = headers or {}
        self.subprotocol = subprotocol
        self.offered_subprotocols = offered_subprotocols or []
        self.peer = peer
        self._write_lock = asyncio.Lock()
        self._close_sent = False
        self.closed = False
        self.close_code: int | None = None
        self.close_reason: str = ""

    # -- handshake ---------------------------------------------------------
    @classmethod
    async def accept(
        cls,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
        request: HttpRequest,
        *,
        select_subprotocol: bool = True,
    ) -> "WebSocket":
        path, query = parse_query(request.target)
        headers = request.headers
        key = headers.get("sec-websocket-key", "")
        if not key:
            await write_http_response(
                writer, 400, {"detail": "missing Sec-WebSocket-Key"}, content_type="application/json"
            )
            raise WebSocketProtocolError("missing Sec-WebSocket-Key")
        offered = [
            item.strip()
            for item in headers.get("sec-websocket-protocol", "").split(",")
            if item.strip()
        ]
        # Real Hermes 1.1.0 recording: a query-token / query-ticket connection gets no
        # Sec-WebSocket-Protocol echo (ws.subprotocol=None); a ticket offered as the
        # ``hermes-gateway-ticket.<ticket>`` subprotocol (native dial) selects the stable
        # ``hermes-gateway-v1``. The caller decides via ``select_subprotocol``.
        selected = "hermes-gateway-v1" if (select_subprotocol and "hermes-gateway-v1" in offered) else None
        peer = ""
        try:
            peer = str(writer.get_extra_info("peername") or "")
        except Exception:
            peer = ""
        lines = [
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Accept: " + build_accept(key),
        ]
        if selected:
            lines.append("Sec-WebSocket-Protocol: " + selected)
        writer.write(("\r\n".join(lines) + "\r\n\r\n").encode("latin-1"))
        await writer.drain()
        return cls(
            reader,
            writer,
            path=path,
            query=query,
            headers=headers,
            subprotocol=selected,
            offered_subprotocols=offered,
            peer=peer,
        )

    # -- raw frames --------------------------------------------------------
    async def _read_frame(self) -> tuple[bool, int, bytes]:
        head = await self.reader.readexactly(2)
        first, second = head[0], head[1]
        fin = bool(first & 0x80)
        opcode = first & 0x0F
        masked = bool(second & 0x80)
        length = second & 0x7F
        if length == 126:
            (length,) = struct.unpack("!H", await self.reader.readexactly(2))
        elif length == 127:
            (length,) = struct.unpack("!Q", await self.reader.readexactly(8))
        if length > MAX_FRAME_BYTES:
            await self.send_close(1009, "frame too large")
            raise WebSocketClosed(1009, "frame too large")
        if not masked:
            # RFC 6455: client-to-server frames MUST be masked.
            await self.send_close(1002, "unmasked client frame")
            raise WebSocketProtocolError("unmasked client frame")
        mask_key = await self.reader.readexactly(4)
        payload = await self.reader.readexactly(length) if length else b""
        if masked and payload:
            payload = bytes(byte ^ mask_key[i % 4] for i, byte in enumerate(payload))
        return fin, opcode, payload

    async def _send_frame(self, opcode: int, payload: bytes) -> None:
        async with self._write_lock:
            if self.writer.is_closing():
                raise ConnectionError("connection closed")
            self.writer.write(encode_frame(opcode, payload, mask=False))
            await self.writer.drain()

    async def send_text(self, text: str) -> None:
        await self._send_frame(OP_TEXT, text.encode("utf-8"))

    async def send_json_line(self, payload: Any) -> None:
        await self.send_text(json.dumps(payload, ensure_ascii=False) + "\n")

    async def send_ping(self, payload: bytes = b"") -> None:
        await self._send_frame(OP_PING, payload)

    async def send_pong(self, payload: bytes = b"") -> None:
        await self._send_frame(OP_PONG, payload)

    async def send_close(self, code: int = 1000, reason: str = "") -> None:
        async with self._write_lock:
            if self._close_sent:
                return
            self._close_sent = True
            body = struct.pack("!H", code & 0xFFFF) + reason.encode("utf-8")[:123]
            try:
                if not self.writer.is_closing():
                    self.writer.write(encode_frame(OP_CLOSE, body, mask=False))
                    await self.writer.drain()
            except ConnectionError:
                pass
        self.close_code = code
        self.close_reason = reason

    async def close(self, code: int = 1000, reason: str = "") -> None:
        try:
            await self.send_close(code, reason)
        finally:
            await self._close_transport()

    async def _close_transport(self) -> None:
        self.closed = True
        try:
            self.writer.close()
            await asyncio.wait_for(self.writer.wait_closed(), timeout=2)
        except Exception:
            pass

    # -- messages ----------------------------------------------------------
    async def recv_text(self) -> str:
        """Read one complete text message. Raises WebSocketClosed on close/EOF."""
        fragments: list[bytes] = []
        message_opcode: int | None = None
        while True:
            try:
                fin, opcode, payload = await self._read_frame()
            except WebSocketClosed:
                raise
            except asyncio.IncompleteReadError:
                self.closed = True
                raise WebSocketClosed(1006, "eof")
            except (ConnectionError, OSError) as exc:
                self.closed = True
                raise WebSocketClosed(1006, str(exc))
            if opcode == OP_CLOSE:
                code = 1005
                reason = ""
                if len(payload) >= 2:
                    (code,) = struct.unpack("!H", payload[:2])
                    reason = payload[2:].decode("utf-8", "replace")
                self.closed = True
                self.close_code = code
                self.close_reason = reason
                try:
                    await self.send_close(code, reason)
                except Exception:
                    pass
                await self._close_transport()
                raise WebSocketClosed(code, reason)
            if opcode == OP_PING:
                await self.send_pong(payload)
                continue
            if opcode == OP_PONG:
                continue
            if opcode in (OP_TEXT, OP_BINARY):
                if message_opcode is not None:
                    await self.send_close(1002, "interleaved data frames")
                    raise WebSocketProtocolError("interleaved data frames")
                message_opcode = opcode
                fragments = [payload]
            elif opcode == OP_CONT:
                if message_opcode is None:
                    await self.send_close(1002, "unexpected continuation")
                    raise WebSocketProtocolError("unexpected continuation")
                fragments.append(payload)
            else:
                await self.send_close(1002, "unknown opcode")
                raise WebSocketProtocolError("unknown opcode %s" % opcode)
            if fin:
                data = b"".join(fragments)
                if message_opcode == OP_BINARY:
                    return data.decode("utf-8", "replace")
                return data.decode("utf-8")


async def write_http_response(
    writer: asyncio.StreamWriter,
    status: int,
    body: Any = None,
    *,
    content_type: str = "application/json",
    extra_headers: dict[str, str] | None = None,
) -> None:
    if body is None:
        payload = b""
    elif isinstance(body, bytes):
        payload = body
    elif isinstance(body, str):
        payload = body.encode("utf-8")
    else:
        payload = json.dumps(body, ensure_ascii=False).encode("utf-8")
    phrase = _REASON_PHRASES.get(status, "Status")
    lines = [
        "HTTP/1.1 %d %s" % (status, phrase),
        "Content-Type: " + content_type,
        "Content-Length: %d" % len(payload),
        "Connection: close",
        "Cache-Control: no-store",
    ]
    for key, value in (extra_headers or {}).items():
        lines.append("%s: %s" % (key, value))
    try:
        writer.write(("\r\n".join(lines) + "\r\n\r\n").encode("latin-1") + payload)
        await writer.drain()
    except (ConnectionError, OSError):
        pass


class WebSocketClient:
    """Tiny async client used by tests and the reference fixture client."""

    def __init__(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        self.reader = reader
        self.writer = writer
        self.selected_subprotocol: str | None = None
        self.response_headers: dict[str, str] = {}
        self._write_lock = asyncio.Lock()
        self._close_sent = False

    @classmethod
    async def connect(
        cls,
        host: str,
        port: int,
        path: str = "/api/ws",
        *,
        headers: dict[str, str] | None = None,
        subprotocols: list[str] | None = None,
        timeout: float = 10.0,
    ) -> "WebSocketClient":
        return await asyncio.wait_for(
            cls._connect(host, port, path, headers, subprotocols), timeout=timeout
        )

    @classmethod
    async def _connect(
        cls,
        host: str,
        port: int,
        path: str,
        headers: dict[str, str] | None,
        subprotocols: list[str] | None,
    ) -> "WebSocketClient":
        reader, writer = await asyncio.open_connection(host, port)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        lines = [
            "GET %s HTTP/1.1" % path,
            "Host: %s:%d" % (host, port),
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: " + key,
            "Sec-WebSocket-Version: 13",
        ]
        if subprotocols:
            lines.append("Sec-WebSocket-Protocol: " + ", ".join(subprotocols))
        for name, value in (headers or {}).items():
            lines.append("%s: %s" % (name, value))
        writer.write(("\r\n".join(lines) + "\r\n\r\n").encode("latin-1"))
        await writer.drain()
        status_line = await reader.readline()
        if not status_line:
            writer.close()
            raise ConnectionError("server closed during handshake")
        parts = status_line.decode("latin-1").strip().split(" ")
        status = int(parts[1]) if len(parts) > 1 and parts[1].isdigit() else 0
        response_headers: dict[str, str] = {}
        while True:
            raw = await reader.readline()
            if not raw or raw in (b"\r\n", b"\n"):
                break
            decoded = raw.decode("latin-1").rstrip("\r\n")
            k, sep, v = decoded.partition(":")
            if sep:
                response_headers[k.strip().lower()] = v.strip()
        if status != 101:
            writer.close()
            raise WebSocketProtocolError("handshake failed with HTTP %s" % status)
        expected = build_accept(key)
        if response_headers.get("sec-websocket-accept") != expected:
            writer.close()
            raise WebSocketProtocolError("bad Sec-WebSocket-Accept")
        client = cls(reader, writer)
        client.response_headers = response_headers
        client.selected_subprotocol = response_headers.get("sec-websocket-protocol")
        return client

    async def _send_frame(self, opcode: int, payload: bytes) -> None:
        async with self._write_lock:
            self.writer.write(encode_frame(opcode, payload, mask=True))
            await self.writer.drain()

    async def send_text(self, text: str) -> None:
        await self._send_frame(OP_TEXT, text.encode("utf-8"))

    async def send_json_line(self, payload: Any) -> None:
        await self.send_text(json.dumps(payload, ensure_ascii=False) + "\n")

    async def ping(self, payload: bytes = b"") -> None:
        await self._send_frame(OP_PING, payload)

    async def send_close(self, code: int = 1000, reason: str = "") -> None:
        if self._close_sent:
            return
        self._close_sent = True
        body = struct.pack("!H", code & 0xFFFF) + reason.encode("utf-8")[:123]
        try:
            await self._send_frame(OP_CLOSE, body)
        except (ConnectionError, OSError):
            pass

    async def close(self, code: int = 1000, reason: str = "") -> None:
        try:
            await self.send_close(code, reason)
        except Exception:
            pass
        try:
            self.writer.close()
            await asyncio.wait_for(self.writer.wait_closed(), timeout=2)
        except Exception:
            pass

    async def recv_text(self, timeout: float | None = None) -> str:
        async def _read() -> str:
            fragments: list[bytes] = []
            message_opcode: int | None = None
            while True:
                head = await self.reader.readexactly(2)
                first, second = head[0], head[1]
                fin = bool(first & 0x80)
                opcode = first & 0x0F
                masked = bool(second & 0x80)
                length = second & 0x7F
                if length == 126:
                    (length,) = struct.unpack("!H", await self.reader.readexactly(2))
                elif length == 127:
                    (length,) = struct.unpack("!Q", await self.reader.readexactly(8))
                if length > MAX_FRAME_BYTES:
                    raise WebSocketProtocolError("frame too large")
                key = await self.reader.readexactly(4) if masked else b""
                payload = await self.reader.readexactly(length) if length else b""
                if masked and payload:
                    payload = bytes(byte ^ key[i % 4] for i, byte in enumerate(payload))
                if opcode == OP_CLOSE:
                    code = 1005
                    reason = ""
                    if len(payload) >= 2:
                        (code,) = struct.unpack("!H", payload[:2])
                        reason = payload[2:].decode("utf-8", "replace")
                    await self.send_close(code, reason)
                    raise WebSocketClosed(code, reason)
                if opcode == OP_PING:
                    await self._send_frame(OP_PONG, payload)
                    continue
                if opcode == OP_PONG:
                    continue
                if opcode in (OP_TEXT, OP_BINARY):
                    message_opcode = opcode
                    fragments = [payload]
                elif opcode == OP_CONT:
                    fragments.append(payload)
                else:
                    raise WebSocketProtocolError("unknown opcode %s" % opcode)
                if fin:
                    return b"".join(fragments).decode("utf-8")

        if timeout is None:
            return await _read()
        return await asyncio.wait_for(_read(), timeout=timeout)
