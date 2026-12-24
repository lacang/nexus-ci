"""Reference client for the Hermes gateway fixture.

Two layers, both stdlib-only:

* :func:`http_request` — one-shot HTTP request to the fixture's REST surface.
* :class:`FixtureClient` — NDJSON JSON-RPC over WebSocket with a background reader that
  separates responses, events and server→client requests (``approval`` / ``clarify``), and
  keeps an inspectable event log.

Tests, the iOS core package and the UI harness can reuse this client as the protocol
reference; it intentionally does not depend on the simulator's internals.
"""

from __future__ import annotations

import asyncio
import json
from dataclasses import dataclass, field
from typing import Any, Callable
from urllib.parse import quote, urlencode

from .wsproto import WebSocketClient, WebSocketClosed, parse_query


class RpcError(Exception):
    """A JSON-RPC error response."""

    def __init__(self, code: int, message: str, data: Any = None) -> None:
        super().__init__("JSON-RPC error %s: %s" % (code, message))
        self.code = code
        self.message = message
        self.data = data


@dataclass
class HttpResponse:
    status: int
    headers: dict[str, str]
    body: bytes

    def json(self) -> Any:
        return json.loads(self.body.decode("utf-8")) if self.body else None


async def http_request(
    port: int,
    method: str,
    path: str,
    *,
    host: str = "127.0.0.1",
    body: Any = None,
    token: str | None = None,
    headers: dict[str, str] | None = None,
    timeout: float = 10.0,
) -> HttpResponse:
    """Issue one HTTP/1.1 request against ``host:port`` (Connection: close)."""
    if body is None:
        payload = b""
    elif isinstance(body, bytes):
        payload = body
    elif isinstance(body, str):
        payload = body.encode("utf-8")
    else:
        payload = json.dumps(body, ensure_ascii=False).encode("utf-8")
    lines = [
        "%s %s HTTP/1.1" % (method, path),
        "Host: %s:%d" % (host, port),
        "Connection: close",
        "Accept: application/json",
    ]
    if payload and (headers is None or "Content-Type" not in headers):
        lines.append("Content-Type: application/json")
    if payload:
        lines.append("Content-Length: %d" % len(payload))
    if token is not None:
        lines.append("Authorization: Bearer " + token)
    for name, value in (headers or {}).items():
        lines.append("%s: %s" % (name, value))
    reader, writer = await asyncio.wait_for(asyncio.open_connection(host, port), timeout=timeout)
    try:
        writer.write(("\r\n".join(lines) + "\r\n\r\n").encode("utf-8") + payload)
        await writer.drain()
        status_line = await asyncio.wait_for(reader.readline(), timeout=timeout)
        if not status_line:
            raise ConnectionError("empty HTTP response")
        parts = status_line.decode("latin-1").strip().split(" ")
        status = int(parts[1])
        response_headers: dict[str, str] = {}
        while True:
            raw = await asyncio.wait_for(reader.readline(), timeout=timeout)
            if not raw or raw in (b"\r\n", b"\n"):
                break
            decoded = raw.decode("latin-1").rstrip("\r\n")
            key, sep, value = decoded.partition(":")
            if sep:
                response_headers[key.strip().lower()] = value.strip()
        if response_headers.get("content-length"):
            data = await asyncio.wait_for(
                reader.readexactly(int(response_headers["content-length"])), timeout=timeout
            )
        else:
            data = await asyncio.wait_for(reader.read(), timeout=timeout)
        return HttpResponse(status=status, headers=response_headers, body=data)
    finally:
        try:
            writer.close()
            await writer.wait_closed()
        except Exception:
            pass


@dataclass
class EventRecord:
    type: str
    session_id: str | None
    payload: dict[str, Any]
    seq: int | None
    raw: dict[str, Any] = field(default_factory=dict)

    @classmethod
    def from_message(cls, message: dict[str, Any]) -> "EventRecord":
        params = message.get("params") or {}
        return cls(
            type=str(params.get("type") or ""),
            session_id=params.get("session_id"),
            payload=params.get("payload") or {},
            seq=params.get("seq"),
            raw=params,
        )


class FixtureClient:
    """NDJSON JSON-RPC client with event/server-request routing.

    Usage::

        client = await FixtureClient.connect(port, token=TOKEN)
        ready = await client.wait_event(type="gateway.ready")
        result = await client.call("session.create", {"source": "gui"})
        await client.call("prompt.submit", {"session_id": result["session_id"], "text": "hi"})
        events = await client.collect_until(lambda e: e.type == "message.complete")
    """

    def __init__(self, ws: WebSocketClient, reported_url: str = "") -> None:
        self.ws = ws
        self.reported_url = reported_url
        self.events: list[EventRecord] = []
        self.server_requests: list[dict[str, Any]] = []
        self.protocol_errors: list[str] = []
        self.late_responses: list[dict[str, Any]] = []
        self.close_code: int | None = None
        self.close_reason: str = ""
        self.closed = asyncio.Event()
        self._pending: dict[Any, asyncio.Future] = {}
        self._next_id = 0
        self._event_cursor = 0
        self._server_request_cursor = 0
        self._reader_task: asyncio.Task | None = None
        self._event_signal = asyncio.Event()
        self._request_signal = asyncio.Event()
        self._closed_error: Exception | None = None

    # -- construction ------------------------------------------------------
    @classmethod
    async def connect(
        cls,
        port: int,
        *,
        host: str = "127.0.0.1",
        path: str = "/api/ws",
        token: str | None = None,
        ticket: str | None = None,
        subprotocols: list[str] | None = None,
        headers: dict[str, str] | None = None,
        timeout: float = 10.0,
    ) -> "FixtureClient":
        query: dict[str, str] = {}
        if token is not None:
            query["token"] = token
        if ticket is not None:
            query["ticket"] = ticket
        target_path = path
        if query:
            target_path += "?" + urlencode(query)
        if subprotocols is None:
            subprotocols = ["hermes-gateway-v1"]
        ws = await WebSocketClient.connect(
            host, port, target_path, headers=headers, subprotocols=subprotocols, timeout=timeout
        )
        client = cls(ws, reported_url="ws://%s:%d%s" % (host, port, path))
        client._reader_task = asyncio.ensure_future(client._read_loop())
        return client

    @property
    def selected_subprotocol(self) -> str | None:
        return self.ws.selected_subprotocol

    # -- reader ------------------------------------------------------------
    async def _read_loop(self) -> None:
        try:
            while True:
                text = await self.ws.recv_text()
                for line in text.splitlines():
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        message = json.loads(line)
                    except ValueError:
                        self.protocol_errors.append(line)
                        continue
                    if isinstance(message, dict):
                        self._dispatch(message)
                    else:
                        self.protocol_errors.append(line)
        except WebSocketClosed as exc:
            self.close_code = exc.code
            self.close_reason = exc.reason
            self._closed_error = exc
        except asyncio.CancelledError:
            raise
        except Exception as exc:  # pragma: no cover - transport edge
            self.close_code = 1006
            self.close_reason = str(exc)
            self._closed_error = exc
        finally:
            self.closed.set()
            for future in self._pending.values():
                if not future.done():
                    future.set_exception(
                        self._closed_error or WebSocketClosed(self.close_code or 1006, self.close_reason)
                    )

    def _dispatch(self, message: dict[str, Any]) -> None:
        method = message.get("method")
        msg_id = message.get("id")
        if method == "event":
            record = EventRecord.from_message(message)
            self.events.append(record)
            self._event_signal.set()
            return
        if method is not None and msg_id is not None:
            self.server_requests.append(message)
            self._request_signal.set()
            return
        if msg_id is not None and ("result" in message or "error" in message):
            future = self._pending.pop(msg_id, None)
            if future is not None and not future.done():
                future.set_result(message)
            else:
                self.late_responses.append(message)
            return
        if "result" in message or "error" in message:
            self.late_responses.append(message)
            return
        self.protocol_errors.append(json.dumps(message, ensure_ascii=False))

    # -- requests ----------------------------------------------------------
    def next_id(self) -> int:
        self._next_id += 1
        return self._next_id

    async def send_raw(self, message: dict[str, Any]) -> None:
        await self.ws.send_json_line(message)

    async def call(self, method: str, params: dict[str, Any] | None = None, *, timeout: float = 10.0) -> Any:
        msg_id = self.next_id()
        future: asyncio.Future = asyncio.get_running_loop().create_future()
        self._pending[msg_id] = future
        request: dict[str, Any] = {"jsonrpc": "2.0", "id": msg_id, "method": method}
        if params is not None:
            request["params"] = params
        await self.ws.send_json_line(request)
        try:
            message = await asyncio.wait_for(future, timeout=timeout)
        except asyncio.TimeoutError:
            self._pending.pop(msg_id, None)
            raise TimeoutError("no JSON-RPC response for %s within %ss" % (method, timeout))
        if "error" in message and message["error"] is not None:
            error = message["error"]
            raise RpcError(error.get("code"), error.get("message", ""), error.get("data"))
        return message.get("result")

    async def call_error(
        self, method: str, params: dict[str, Any] | None = None, *, timeout: float = 10.0
    ) -> RpcError:
        try:
            await self.call(method, params, timeout=timeout)
        except RpcError as exc:
            return exc
        raise AssertionError("expected an error response for %s" % method)

    async def answer_request(self, request_id: Any, result: Any = None, *, error: dict | None = None) -> None:
        message: dict[str, Any] = {"jsonrpc": "2.0", "id": request_id}
        if error is not None:
            message["error"] = error
        else:
            message["result"] = result if result is not None else {}
        await self.ws.send_json_line(message)

    # -- waiting helpers ---------------------------------------------------
    async def wait_event(
        self,
        *,
        type: str | None = None,
        session_id: str | None = None,
        predicate: Callable[[EventRecord], bool] | None = None,
        timeout: float = 10.0,
    ) -> EventRecord:
        deadline = asyncio.get_running_loop().time() + timeout
        while True:
            for index in range(self._event_cursor, len(self.events)):
                event = self.events[index]
                if type is not None and event.type != type:
                    continue
                if session_id is not None and event.session_id != session_id:
                    continue
                if predicate is not None and not predicate(event):
                    continue
                self._event_cursor = index + 1
                return event
            if self.closed.is_set():
                raise WebSocketClosed(self.close_code or 1006, self.close_reason)
            remaining = deadline - asyncio.get_running_loop().time()
            if remaining <= 0:
                raise TimeoutError(
                    "timed out waiting for event type=%s session=%s (have %d events)"
                    % (type, session_id, len(self.events))
                )
            self._event_signal.clear()
            try:
                await asyncio.wait_for(self._event_signal.wait(), timeout=min(remaining, 0.5))
            except asyncio.TimeoutError:
                pass

    async def collect_until(
        self,
        predicate: Callable[[EventRecord], bool],
        *,
        session_id: str | None = None,
        timeout: float = 10.0,
        max_events: int = 5000,
    ) -> list[EventRecord]:
        """Consume events in order until ``predicate(event)`` is true (inclusive)."""
        collected: list[EventRecord] = []
        deadline = asyncio.get_running_loop().time() + timeout
        while True:
            remaining = deadline - asyncio.get_running_loop().time()
            if remaining <= 0:
                raise TimeoutError("timed out collecting events (got %d)" % len(collected))
            batch = self.events[self._event_cursor :]
            self._event_cursor = len(self.events)
            for event in batch:
                if session_id is not None and event.session_id != session_id:
                    continue
                collected.append(event)
                if predicate(event):
                    return collected
                if len(collected) >= max_events:
                    raise AssertionError("event limit reached")
            if self.closed.is_set():
                raise WebSocketClosed(self.close_code or 1006, self.close_reason)
            self._event_signal.clear()
            remaining = deadline - asyncio.get_running_loop().time()
            if remaining <= 0:
                continue
            try:
                await asyncio.wait_for(self._event_signal.wait(), timeout=min(remaining, 0.5))
            except asyncio.TimeoutError:
                pass

    async def wait_event_seq(self, event_type: str, session_id: str, timeout: float = 10.0) -> list[EventRecord]:
        return await self.collect_until(
            lambda e: e.type == event_type and (session_id is None or e.session_id == session_id),
            session_id=session_id,
            timeout=timeout,
        )

    async def wait_server_request(
        self, method: str | None = None, *, timeout: float = 10.0
    ) -> dict[str, Any]:
        deadline = asyncio.get_running_loop().time() + timeout
        while True:
            for index in range(self._server_request_cursor, len(self.server_requests)):
                request = self.server_requests[index]
                if method is None or request.get("method") == method:
                    self._server_request_cursor = index + 1
                    return request
            if self.closed.is_set():
                raise WebSocketClosed(self.close_code or 1006, self.close_reason)
            remaining = deadline - asyncio.get_running_loop().time()
            if remaining <= 0:
                raise TimeoutError("timed out waiting for server request %s" % (method,))
            self._request_signal.clear()
            try:
                await asyncio.wait_for(self._request_signal.wait(), timeout=min(remaining, 0.5))
            except asyncio.TimeoutError:
                pass

    async def wait_closed(self, timeout: float = 10.0) -> int | None:
        try:
            await asyncio.wait_for(self.closed.wait(), timeout=timeout)
        except asyncio.TimeoutError:
            raise TimeoutError("connection was not closed within %ss" % timeout)
        return self.close_code

    # -- lifecycle ---------------------------------------------------------
    async def close(self, code: int = 1000, reason: str = "") -> None:
        try:
            await self.ws.close(code, reason)
        except Exception:
            pass
        if self._reader_task is not None and not self._reader_task.done():
            self._reader_task.cancel()
            try:
                await self._reader_task
            except (asyncio.CancelledError, Exception):
                pass
        self.closed.set()


def ws_path_with_query(path: str, **query: str) -> str:
    if not query:
        return path
    return path + "?" + urlencode({k: v for k, v in query.items() if v is not None})


def quote_path_segment(value: str) -> str:
    return quote(value, safe="")
