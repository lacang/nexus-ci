"""Deterministic Hermes gateway simulator (WS ``/api/ws`` + minimal REST ``/api/*``).

The simulator mirrors the protocol surface audited in
``docs/hermes-integration/M1-官方源码许可证与协议审计.md`` §3 (M1): WebSocket upgrade with
``hermes-gateway-v1``, token / one-time ticket auth (close 4401 on failure), NDJSON JSON-RPC,
``gateway.ready``, session lifecycle, prompt streaming, tool/approval/clarify server→client
requests, replay with ``snapshot_required``, and the REST endpoints a mobile client needs.

Design constraints:
* stdlib only (no ``websockets`` / ``aiohttp`` / ``fastapi``);
* deterministic, in-memory state; nothing is written to disk and no real credentials exist;
* the fixture never contacts a real Hermes gateway or the network.

See ``docs/hermes-integration/FIXTURES.md`` for the supported matrix and divergence notes.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import time
import uuid
from dataclasses import dataclass, field
from typing import Any, Callable
from urllib.parse import unquote, urlsplit

from .scenarios import ScenarioConfig, get_scenario
from .wsproto import (
    HttpRequest,
    WebSocket,
    WebSocketClosed,
    WebSocketProtocolError,
    parse_query,
    read_http_body,
    read_http_request,
    write_http_response,
)

PROFILE_ID = "default"
INSTANCE_ID = "fixture-instance"
MODEL_ID = "fixture-model"
SKIN = {
    "name": "fixture",
    "description": "Deterministic fixture skin",
    "colors": {"accent": "#7c5cff", "background": "#101014", "foreground": "#f5f5f7"},
    "light_colors": {},
    "dark_colors": {},
    "branding": {},
    "banner_logo": "",
    "banner_hero": "",
    "tool_prefix": "",
    "help_header": "",
}

#: ``runtime.describe`` capability set from hermes-agent main@50deabc
#: (gateway/session_controls.py:786-796).
CANONICAL_CAPABILITIES = [
    "durable-admission-v1",
    "event-replay-v1",
    "local-cli-create-v1",
    "acp-editor-policy-v1",
    "acp-session-mcp-v1",
    "clarify-batch-v1",
    "plugin-rpc-v1",
    "session-client-v1",
    "session-transcript-v1",
    "session-list-picker-v1",
    "session-list-cursor-v1",
    "client-identity-v1",
    "client-activity-v1",
    "slash-exec-attachments-v1",
]
SESSION_CREATE_SOURCES = ["acp", "cli", "gui", "oneshot", "tool", "tui"]
SESSION_CREATE_PARAMETERS = [
    "client",
    "cwd",
    "hidden",
    "max_turns",
    "model",
    "project_id",
    "provider",
    "reasoning",
    "request_id",
    "run_budget",
    "safe_mode",
    "skills",
    "source",
    "title",
    "toolsets",
    "yolo",
]
SERVER_REQUEST_METHODS = ["approval", "clarify", "sudo", "secret"]

PUBLIC_REST_PATHS = frozenset(
    {
        "/api/health",
        "/api/status",
        "/api/config/defaults",
        "/api/config/schema",
        "/api/model/info",
        "/api/dashboard/themes",
        "/api/dashboard/plugins",
        "/api/cron/fire",
        "/api/auth/providers",
    }
)

_LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})
_INSTALL_KEY_RE = re.compile(r"^[A-Za-z0-9_-]{32,256}\Z")
SOURCE_ALIASES = {"desktop": "gui", "webui": "gui"}
_APPROVAL_CHOICES = ("once", "session", "always", "deny")
_APPROVAL_KINDS = ("command", "access", "network", "schedule", "schedule_edit")
_MUTATION_OPS = (
    "rename",
    "archive",
    "sidebar",
    "branch",
    "delete",
    "rewind",
    "reset",
    "model",
    "reasoning",
    "workspace",
    "edit_policy",
    "compress",
    "import",
)


def _now() -> float:
    return time.time()


def utf16_units(text: str) -> int:
    return len(text.encode("utf-16-le")) // 2


def split_chunks(text: str, size: int) -> list[str]:
    if not text:
        return []
    size = max(1, int(size))
    return [text[index : index + size] for index in range(0, len(text), size)]


def _new_id(prefix: str) -> str:
    return "%s-%s" % (prefix, uuid.uuid4().hex[:12])


class RpcFault(Exception):
    """A JSON-RPC error response."""

    def __init__(self, code: int, message: str, data: dict[str, Any] | None = None) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.data = data


class _TurnAborted(Exception):
    """Internal: the simulated server restart dropped the in-flight turn."""


class _TurnInterrupted(Exception):
    """Internal: a user/tool interrupt arrived before the turn began streaming."""


@dataclass
class Admission:
    admission_id: str
    input_id: str
    submission_id: str | None
    text: str
    sequence: int
    session_id: str
    status: str = "queued"  # queued | started | terminal
    outcome: str | None = None
    execution_generation: int | None = None
    cancelled_input_ids: list[str] | None = None
    terminal_input_ids: list[str] | None = None
    result: dict[str, Any] | None = None
    usage: dict[str, Any] | None = None

    def receipt(self, session: "SessionState") -> dict[str, Any]:
        receipt: dict[str, Any] = {
            "admission_id": self.admission_id,
            "ref": {"profile_id": PROFILE_ID, "session_id": session.session_id},
            "sequence": self.sequence,
            "status": self.status,
            "outcome": self.outcome,
            "authority_epoch": session.authority_epoch,
            "execution_generation": self.execution_generation,
        }
        if self.cancelled_input_ids is not None:
            receipt["cancelled_input_ids"] = list(self.cancelled_input_ids)
        if self.terminal_input_ids is not None:
            receipt["terminal_input_ids"] = list(self.terminal_input_ids)
        return receipt

    def pending_entry(self, session: "SessionState") -> dict[str, Any]:
        entry = self.receipt(session)
        entry.update({"input_id": self.input_id, "text": self.text, "controls": ["steer", "replace"]})
        return entry


@dataclass
class OpenRequest:
    id: str
    method: str  # approval | clarify
    params: dict[str, Any]
    session_id: str
    prompt_id: str
    execution_generation: int
    future: asyncio.Future
    choices: list[str] = field(default_factory=list)
    kind: str = "approval"
    resolved: bool = False
    created_at: float = field(default_factory=_now)
    deadline_at: float | None = None
    locks: dict[str, Any] = field(default_factory=dict)

    def entry(self) -> dict[str, Any]:
        return {"id": self.id, "method": self.method, "params": self.params}


@dataclass
class TurnContext:
    turn_id: str
    admission: Admission
    events_emitted: int = 0
    pause_on_interrupt: bool = False
    steers: list[str] = field(default_factory=list)


@dataclass
class SessionState:
    session_id: str
    stored_session_id: str
    title: str
    source: str
    created_at: float
    model: str = MODEL_ID
    provider: str = "fixture"
    replay_epoch: str = field(default_factory=lambda: uuid.uuid4().hex)
    authority_epoch: int = 1
    subscription_id: str = field(default_factory=lambda: _new_id("sub"))
    messages: list[dict[str, Any]] = field(default_factory=list)
    events: list[dict[str, Any]] = field(default_factory=list)
    discarded_through: int = 0
    last_sequence: int = 0
    revision: int = 0
    execution_generation: int = 0
    running: bool = False
    execution_state: str = "idle"
    archived: bool = False
    hidden: bool = False
    deleted: bool = False
    queue_held: bool = False
    queue: list[Admission] = field(default_factory=list)
    admissions: dict[str, Admission] = field(default_factory=dict)
    submissions: dict[str, str] = field(default_factory=dict)
    admission_sequence: int = 0
    open_requests: dict[str, OpenRequest] = field(default_factory=dict)
    prompts: dict[str, OpenRequest] = field(default_factory=dict)
    resolved_prompt_ids: set[str] = field(default_factory=set)
    resolved_request_ids: set[str] = field(default_factory=set)
    viewers: set["Connection"] = field(default_factory=set)
    subscriptions: dict[str, str] = field(default_factory=dict)  # conn.id -> subscription id
    mutation_results: dict[str, dict[str, Any]] = field(default_factory=dict)
    info: dict[str, Any] = field(default_factory=dict)
    todo_state: dict[str, Any] | None = None
    current_turn: TurnContext | None = None
    interrupt_event: asyncio.Event | None = None
    restart_abort: bool = False
    row_id: int = 0
    last_active_at: float = field(default_factory=_now)

    def next_row_id(self) -> int:
        self.row_id += 1
        return self.row_id


@dataclass(eq=False)
class Connection:
    id: str
    ws: WebSocket
    server_requests_capable: bool = False
    client_label: dict[str, Any] | None = None
    subscriptions: dict[str, str] = field(default_factory=dict)  # session_id -> subscription id
    alive: bool = True

    async def send(self, message: dict[str, Any]) -> bool:
        if not self.alive:
            return False
        try:
            await self.ws.send_json_line(message)
            return True
        except Exception:
            self.alive = False
            return False


class HttpClientError(Exception):
    def __init__(self, status: int, detail: Any, headers: dict[str, str] | None = None) -> None:
        super().__init__(str(detail))
        self.status = status
        self.detail = detail
        self.headers = headers or {}


def _default_cron_jobs() -> list[dict[str, Any]]:
    now = _now()
    return [
        {
            "id": "fixture-job-1",
            "job_id": "fixture-job-1",
            "name": "Fixture Daily Summary",
            "schedule": "0 9 * * *",
            "schedule_display": "0 9 * * *",
            "prompt": "Summarize today's fixture data.",
            "enabled": True,
            "paused": False,
            "state": "active",
            "deliver": "push",
            "profile": "default",
            "created_at": now,
            "next_run_at": now + 3600,
        }
    ]


class GatewaySimulator:
    """In-process Hermes gateway fixture.

    ``await GatewaySimulator(...).start()`` binds an ephemeral port (``port=0``) and returns
    the simulator; ``sim.port`` holds the bound port. ``await sim.stop()`` tears everything
    down. For a process-level server see ``cli.py`` / ``gateway_fixture.py``.
    """

    def __init__(
        self,
        *,
        host: str = "127.0.0.1",
        port: int = 19501,
        token: str = "fixture-token",
        auth_required: bool = True,
        scenario: str = "normal",
        scenario_overrides: dict[str, Any] | None = None,
        control_enabled: bool = True,
    ) -> None:
        if not token:
            raise ValueError("token must not be empty")
        self.host = host
        self.port = port
        self.token = token
        self.auth_required = auth_required
        self.control_enabled = control_enabled
        self.scenario: ScenarioConfig = get_scenario(scenario, scenario_overrides)
        self.scenario_name = self.scenario.name

        self.sessions: dict[str, SessionState] = {}
        self.connections: dict[str, Connection] = {}
        self.tickets: dict[str, float] = {}
        self.pairing: dict[str, Any] | None = None
        self.cron_jobs: list[dict[str, Any]] = _default_cron_jobs()

        self.authority_epoch = 1
        self.replay_epoch = uuid.uuid4().hex
        self.instance_id = INSTANCE_ID
        self.started_at = _now()

        self._server: asyncio.AbstractServer | None = None
        self._tasks: set[asyncio.Task] = set()
        self._create_requests: dict[str, str] = {}
        self._deleted_mutation_results: dict[str, dict[str, Any]] = {}
        self._request_seq = 0
        self._prompt_seq = 0
        self._admission_seq = 0
        self._ticket_seq = 0
        self._stopped = False
        self._resetting = False
        self._disconnect_fired = False
        self._methods: dict[str, Callable[[Connection, dict[str, Any]], Any]] = {
            "session.create": self.rpc_session_create,
            "session.resume": self.rpc_session_resume,
            "session.detach": self.rpc_session_detach,
            "session.list": self.rpc_session_list,
            "session.transcript": self.rpc_session_transcript,
            "session.events.since": self.rpc_session_events_since,
            "session.interrupt": self.rpc_session_interrupt,
            "session.steer": self.rpc_session_steer,
            "session.redirect": self.rpc_session_redirect,
            "session.mutate": self.rpc_session_mutate,
            "prompt.submit": self.rpc_prompt_submit,
            "prompt.cancel": self.rpc_prompt_cancel,
            "prompt.receipt": self.rpc_prompt_receipt,
            "prompt.resume_queue": self.rpc_prompt_resume_queue,
            "prompt.steer_queued": self.rpc_prompt_steer_queued,
            "prompt.replace_queued": self.rpc_prompt_replace_queued,
            "prompt.background": self.rpc_prompt_background,
            "prompt.btw": self.rpc_prompt_btw,
            "approval.respond": self.rpc_approval_respond,
            "approval.pending": self.rpc_approval_pending,
            "approval.received": self.rpc_approval_received,
            "approval.save_rule": self.rpc_approval_save_rule,
            "clarify.respond": self.rpc_clarify_respond,
            "clarify.lock": self.rpc_clarify_lock,
            "request.answer": self.rpc_request_answer,
            "runtime.describe": self.rpc_runtime_describe,
            "client.hello": self.rpc_client_hello,
            "client.capabilities": self.rpc_client_capabilities,
            "client.activity": self.rpc_client_activity,
            "gateway.capabilities": self.rpc_gateway_capabilities,
            "ping": self.rpc_ping,
            "config.get": self.rpc_config_get,
        }

    # ------------------------------------------------------------------
    # lifecycle
    # ------------------------------------------------------------------
    async def start(self) -> "GatewaySimulator":
        self._server = await asyncio.start_server(self._handle_client, self.host, self.port)
        sockets = self._server.sockets or []
        if sockets:
            self.port = sockets[0].getsockname()[1]
        return self

    async def stop(self) -> None:
        self._stopped = True
        if self._server is not None:
            self._server.close()
            try:
                await self._server.wait_closed()
            except Exception:
                pass
            self._server = None
        await self._close_all_connections(1001, "fixture stopping")
        await self._cancel_tasks()

    async def reset(self, scenario_name: str | None = None, overrides: dict[str, Any] | None = None) -> None:
        """Clear all fixture state and (optionally) switch scenario."""
        self._resetting = True
        try:
            await self._close_all_connections(1001, "fixture reset")
            await self._cancel_tasks()
            self.sessions.clear()
        finally:
            self._resetting = False
        self._disconnect_fired = False
        self.connections.clear()
        self.tickets.clear()
        self.pairing = None
        self.cron_jobs = _default_cron_jobs()
        self._create_requests.clear()
        self._deleted_mutation_results.clear()
        self._request_seq = 0
        self._prompt_seq = 0
        self._admission_seq = 0
        self._ticket_seq = 0
        self._bump_epoch()
        if scenario_name is not None:
            self.set_scenario(scenario_name, overrides)

    def set_scenario(self, name: str, overrides: dict[str, Any] | None = None) -> ScenarioConfig:
        config = get_scenario(name, overrides)
        self.scenario = config
        self.scenario_name = name
        self._disconnect_fired = False
        return config

    async def _cancel_tasks(self) -> None:
        tasks = [task for task in self._tasks if not task.done()]
        for task in tasks:
            task.cancel()
        if tasks:
            await asyncio.gather(*tasks, return_exceptions=True)
        self._tasks.clear()

    async def _close_all_connections(self, code: int, reason: str) -> int:
        connections = list(self.connections.values())
        for conn in connections:
            conn.alive = False
            try:
                await conn.ws.close(code, reason)
            except Exception:
                pass
        self.connections.clear()
        return len(connections)

    def _bump_epoch(self) -> None:
        """Simulate a process restart: new epochs, empty replay rings, abandoned turns."""
        self.authority_epoch += 1
        self.replay_epoch = uuid.uuid4().hex
        for session in self.sessions.values():
            session.authority_epoch = self.authority_epoch
            session.replay_epoch = uuid.uuid4().hex
            session.last_sequence = 0
            session.events = []
            session.discarded_through = 0
            if session.running:
                session.restart_abort = True
                if session.interrupt_event is not None:
                    session.interrupt_event.set()

    async def _simulate_disconnect(
        self, code: int | None = None, reason: str | None = None, bump_epoch: bool = True
    ) -> int:
        code = int(code if code is not None else self.scenario.disconnect_code)
        reason = reason if reason is not None else self.scenario.disconnect_reason
        closed = await self._close_all_connections(code, reason)
        if bump_epoch:
            self._bump_epoch()
        return closed

    # ------------------------------------------------------------------
    # connection dispatch
    # ------------------------------------------------------------------
    async def _handle_client(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        try:
            request = await read_http_request(reader)
            if request is None:
                return
            path, query = parse_query(request.target)
            upgrade = request.headers.get("upgrade", "").lower()
            if path == "/api/ws" and upgrade == "websocket":
                await self._handle_ws(request, reader, writer)
                return
            await self._handle_http(request, reader, writer)
        except WebSocketProtocolError:
            pass
        except (ConnectionError, asyncio.IncompleteReadError, asyncio.TimeoutError):
            pass
        except Exception:  # pragma: no cover - defensive: never crash the fixture server
            pass
        finally:
            try:
                writer.close()
                await asyncio.wait_for(writer.wait_closed(), timeout=2)
            except Exception:
                pass

    # -- auth helpers ------------------------------------------------------
    def _token_matches(self, supplied: str | None) -> bool:
        if supplied is None:
            return False
        return hmac.compare_digest(supplied.encode("utf-8"), self.token.encode("utf-8"))

    def _http_authorized(self, headers: dict[str, str]) -> bool:
        if not self.auth_required:
            return True
        auth = headers.get("authorization", "")
        if auth.lower().startswith("bearer ") and self._token_matches(auth[7:].strip()):
            return True
        session_token = headers.get("x-hermes-session-token")
        return self._token_matches(session_token)

    def _ws_auth(self, ws: WebSocket) -> bool:
        if not self.auth_required:
            return True
        query = ws.query
        if self._token_matches(query.get("token")):
            return True
        ticket = query.get("ticket")
        if not ticket:
            for offered in ws.offered_subprotocols:
                if offered.startswith("hermes-gateway-ticket."):
                    ticket = offered[len("hermes-gateway-ticket.") :]
                    break
        if not ticket:
            ticket = ws.headers.get("x-hermes-gateway-ticket")
        if not ticket:
            auth = ws.headers.get("authorization", "")
            if auth.lower().startswith("bearer "):
                return self._token_matches(auth[7:].strip())
        if not ticket:
            session_token = ws.headers.get("x-hermes-session-token")
            return self._token_matches(session_token)
        expiry = self.tickets.pop(ticket, None)
        if expiry is None:
            return False
        if expiry < _now():
            return False
        return True

    async def _handle_ws(
        self, request: HttpRequest, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        try:
            ws = await WebSocket.accept(reader, writer, request)
        except WebSocketProtocolError:
            return
        if not self._ws_auth(ws):
            # The real gateway accepts the socket and closes it with 4401 when auth fails.
            await ws.close(4401, "unauthorized")
            return
        conn = Connection(id=_new_id("conn"), ws=ws)
        self.connections[conn.id] = conn
        try:
            ready = {
                "jsonrpc": "2.0",
                "method": "event",
                "params": {
                    "type": "gateway.ready",
                    "payload": {
                        "skin": SKIN,
                        "skin_etag": "fixture-skin-v1",
                        "change_events": True,
                        "heartbeat": True,
                        "replay_epoch": self.replay_epoch,
                        "resumed_handshake": bool(self.scenario.resumed_handshake),
                        "session_authority": True,
                        "reply_surface": True,
                    },
                },
            }
            if not await conn.send(ready):
                return
            while True:
                try:
                    text = await ws.recv_text()
                except WebSocketClosed:
                    break
                except WebSocketProtocolError:
                    break
                for line in text.splitlines():
                    line = line.strip()
                    if not line:
                        continue
                    await self._on_client_line(conn, line)
        finally:
            conn.alive = False
            self._detach_connection(conn)
            try:
                await ws.close()
            except Exception:
                pass

    def _detach_connection(self, conn: Connection) -> None:
        self.connections.pop(conn.id, None)
        for session_id in list(conn.subscriptions):
            session = self.sessions.get(session_id)
            if session is not None:
                session.viewers.discard(conn)
                session.subscriptions.pop(conn.id, None)
                conn.subscriptions.pop(session_id, None)
        for session in self.sessions.values():
            session.viewers.discard(conn)

    def _attach_connection(self, conn: Connection, session: SessionState) -> str:
        subscription_id = _new_id("sub")
        conn.subscriptions[session.session_id] = subscription_id
        session.subscriptions[conn.id] = subscription_id
        session.viewers.add(conn)
        return subscription_id

    async def _on_client_line(self, conn: Connection, line: str) -> None:
        try:
            message = json.loads(line)
        except ValueError:
            await conn.send(
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}}
            )
            return
        if not isinstance(message, dict):
            await conn.send(
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "invalid request"}}
            )
            return
        method = message.get("method")
        has_id = "id" in message
        msg_id = message.get("id")
        if method == "gateway.ping":
            # tui_gateway/ws.py:1061-1064 — read-loop fast path, never queued behind work.
            await conn.send({"jsonrpc": "2.0", "result": {"ok": True}, "id": msg_id})
            return
        if method is None:
            if has_id and ("result" in message or "error" in message):
                self._resolve_client_response(message)
                return
            await conn.send(
                {"jsonrpc": "2.0", "id": msg_id, "error": {"code": -32600, "message": "invalid request"}}
            )
            return
        if not isinstance(method, str):
            await conn.send(
                {"jsonrpc": "2.0", "id": msg_id, "error": {"code": -32600, "message": "invalid request"}}
            )
            return
        params = message.get("params", {})
        if params is None:
            params = {}
        if not isinstance(params, dict):
            if has_id:
                await conn.send(
                    {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "error": {"code": -32602, "message": "invalid params", "data": {"reason": "params_not_object"}},
                    }
                )
            return
        try:
            handler = self._methods.get(method)
            if handler is None:
                raise RpcFault(-32601, "Method not found", {"method": method})
            result = await handler(conn, params)
        except RpcFault as fault:
            if has_id:
                error: dict[str, Any] = {"code": fault.code, "message": fault.message}
                if fault.data is not None:
                    error["data"] = fault.data
                await conn.send({"jsonrpc": "2.0", "id": msg_id, "error": error})
            return
        except asyncio.CancelledError:
            raise
        except Exception:
            if has_id:
                await conn.send(
                    {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "error": {"code": -32603, "message": "internal error", "data": {"reason": "internal_error"}},
                    }
                )
            return
        if has_id:
            await conn.send({"jsonrpc": "2.0", "id": msg_id, "result": result if result is not None else {}})

    def _resolve_client_response(self, message: dict[str, Any]) -> None:
        msg_id = message.get("id")
        for session in self.sessions.values():
            req = session.open_requests.get(msg_id)
            if req is None:
                continue
            if "error" in message and message["error"] is not None:
                if req.method == "approval":
                    result: dict[str, Any] = {"choice": "deny", "client_error": message["error"]}
                else:
                    result = {"answers": {}, "outcome": "cancelled", "client_error": message["error"]}
            else:
                raw = message.get("result")
                result = raw if isinstance(raw, dict) else {}
            self._resolve_open_request(session, req, result)
            return

    # ------------------------------------------------------------------
    # event + open-request plumbing
    # ------------------------------------------------------------------
    def _session_or_fault(self, params: dict[str, Any]) -> SessionState:
        session_id = params.get("session_id")
        if not isinstance(session_id, str) or not session_id:
            raise RpcFault(4001, "invalid_params", {"reason": "missing_session_id", "field": "session_id"})
        session = self.sessions.get(session_id)
        if session is None or session.deleted:
            raise RpcFault(4001, "not_found", {"reason": "not_found", "session_id": session_id})
        return session

    async def _emit(
        self, session: SessionState, event_type: str, payload: dict[str, Any]
    ) -> dict[str, Any]:
        session.last_sequence += 1
        seq = session.last_sequence
        event_params: dict[str, Any] = {
            "type": event_type,
            "session_id": session.session_id,
            "payload": payload,
            "seq": seq,
            "replay_epoch": session.replay_epoch,
            "authority_epoch": session.authority_epoch,
            "execution_generation": session.execution_generation,
        }
        frame = {"jsonrpc": "2.0", "method": "event", "params": event_params}
        session.events.append(frame)
        limit = max(1, int(self.scenario.replay_limit))
        while len(session.events) > limit:
            dropped = session.events.pop(0)
            dropped_seq = dropped["params"].get("seq", 0)
            if dropped_seq > session.discarded_through:
                session.discarded_through = dropped_seq
        session.last_active_at = _now()
        for conn in list(session.viewers):
            await conn.send(frame)
        return event_params

    async def _global_emit(self, event_type: str, payload: dict[str, Any]) -> None:
        frame = {"jsonrpc": "2.0", "method": "event", "params": {"type": event_type, "payload": payload}}
        for conn in list(self.connections.values()):
            await conn.send(frame)

    async def _turn_emit(
        self, session: SessionState, turn: TurnContext, event_type: str, payload: dict[str, Any]
    ) -> dict[str, Any]:
        params = await self._emit(session, event_type, payload)
        turn.events_emitted += 1
        scenario = self.scenario
        if (
            scenario.disconnect_after_events
            and not self._disconnect_fired
            and turn.events_emitted >= scenario.disconnect_after_events
        ):
            self._disconnect_fired = True
            await self._simulate_disconnect(
                code=scenario.disconnect_code,
                reason=scenario.disconnect_reason,
                bump_epoch=scenario.bump_epoch_on_disconnect,
            )
            raise _TurnAborted()
        if session.restart_abort:
            raise _TurnAborted()
        return params

    def _register_open_request(self, session: SessionState, open_req: OpenRequest) -> None:
        session.open_requests[open_req.id] = open_req
        session.prompts[open_req.prompt_id] = open_req

    async def _send_open_request(self, session: SessionState, open_req: OpenRequest) -> None:
        frame = {
            "jsonrpc": "2.0",
            "id": open_req.id,
            "method": open_req.method,
            "params": open_req.params,
        }
        for conn in list(session.viewers):
            await conn.send(frame)

    def _resolve_open_request(self, session: SessionState, open_req: OpenRequest, result: dict[str, Any]) -> bool:
        session.open_requests.pop(open_req.id, None)
        session.prompts.pop(open_req.prompt_id, None)
        if not open_req.resolved:
            open_req.resolved = True
            session.resolved_prompt_ids.add(open_req.prompt_id)
            session.resolved_request_ids.add(open_req.id)
        if not open_req.future.done():
            open_req.future.set_result(result)
            return True
        return False

    async def _cancel_open_request(self, session: SessionState, open_req: OpenRequest, reason: str) -> None:
        was_open = open_req.id in session.open_requests
        session.open_requests.pop(open_req.id, None)
        session.prompts.pop(open_req.prompt_id, None)
        if not open_req.resolved:
            open_req.resolved = True
            session.resolved_prompt_ids.add(open_req.prompt_id)
            session.resolved_request_ids.add(open_req.id)
        if not open_req.future.done():
            open_req.future.set_result({"__cancelled__": reason})
        if not was_open or session.restart_abort:
            return
        await self._emit(
            session, "request.cancel", {"id": open_req.id, "method": open_req.method, "reason": reason}
        )
        if open_req.method == "approval":
            await self._emit(
                session,
                "approval.cancelled",
                {
                    "session_id": session.session_id,
                    "stored_session_id": session.stored_session_id,
                    "reason": reason,
                    "cancelled_count": 1,
                    "request_ids": [open_req.prompt_id],
                },
            )

    def _open_requests_entries(self, session: SessionState) -> list[dict[str, Any]]:
        return [open_req.entry() for open_req in session.open_requests.values()]

    async def _wait_open_request(
        self,
        session: SessionState,
        open_req: OpenRequest,
        *,
        scenario: ScenarioConfig,
        interrupt_event: asyncio.Event | None,
        mode: str,
        cancel_ms: int,
        timeout_ms: int,
    ) -> tuple[str, Any]:
        timeout: float | None = None
        forced_reason: str | None = None
        if mode == "timeout":
            timeout = timeout_ms / 1000.0
            forced_reason = "timeout"
        elif mode == "cancel":
            timeout = cancel_ms / 1000.0
            forced_reason = "cancelled"
        if interrupt_event is None:
            interrupt_event = asyncio.Event()
        interrupt_task = asyncio.ensure_future(interrupt_event.wait())
        try:
            done, _pending = await asyncio.wait(
                [open_req.future, interrupt_task],
                timeout=timeout,
                return_when=asyncio.FIRST_COMPLETED,
            )
        finally:
            if not interrupt_task.done():
                interrupt_task.cancel()
        if open_req.future in done and not open_req.future.cancelled():
            value = open_req.future.result()
            if isinstance(value, dict) and "__cancelled__" in value:
                return ("cancelled", value["__cancelled__"])
            return ("resolved", value)
        if interrupt_event.is_set():
            await self._cancel_open_request(session, open_req, "interrupt")
            return ("cancelled", "interrupt")
        reason = forced_reason or "timeout"
        await self._cancel_open_request(session, open_req, reason)
        return ("cancelled", reason)

    # ------------------------------------------------------------------
    # session snapshots
    # ------------------------------------------------------------------
    def _info(self, session: SessionState) -> dict[str, Any]:
        return dict(session.info)

    def _pending_prompt_entry(self, req: OpenRequest) -> dict[str, Any]:
        params = req.params
        timeout_ms = params.get("timeout_s") or 300
        created = req.created_at
        deadline = req.deadline_at
        base: dict[str, Any] = {
            "kind": req.method,
            "prompt_id": req.prompt_id,
            "execution_generation": req.execution_generation,
            "choices": list(req.choices),
            "timeout_s": int(timeout_ms),
            "created_at": created,
            "deadline_at": deadline if deadline is not None else created + int(timeout_ms),
            "remaining_s": max(0.0, (deadline if deadline is not None else created + int(timeout_ms)) - _now()),
        }
        if req.method == "approval":
            base.update(
                {
                    "command": params.get("command", ""),
                    "description": params.get("description", ""),
                    "approval_kind": params.get("kind", "command"),
                    "why": "fixture-policy",
                    "restored": False,
                }
            )
        else:
            questions = params.get("questions") or []
            first = questions[0] if questions else {}
            base.update(
                {
                    "question": first.get("question", ""),
                    "multi_select": bool(first.get("multi_select", False)),
                    "restored": False,
                }
            )
        return base

    def _snapshot(self, session: SessionState, subscription_id: str | None = None) -> dict[str, Any]:
        pending = [
            admission.pending_entry(session)
            for admission in list(session.queue)
            if admission.status == "queued"
        ]
        prompts = [self._pending_prompt_entry(req) for req in session.open_requests.values()]
        info = self._info(session)
        return {
            "session_id": session.session_id,
            "stored_session_id": session.stored_session_id,
            "messages": [dict(message) for message in session.messages],
            "message_count": len(session.messages),
            "running": session.running,
            "authority_epoch": session.authority_epoch,
            "replay_epoch": session.replay_epoch,
            "last_sequence": session.last_sequence,
            "subscription_id": subscription_id or session.subscription_id,
            "revision": session.revision,
            "execution_generation": session.execution_generation,
            "pending": pending,
            "queue_held": session.queue_held,
            "prompts": prompts,
            "info": info,
            "pending_connection": None,
            "todo_state": session.todo_state,
            "open_requests": self._open_requests_entries(session),
        }

    def _session_row(self, session: SessionState, picker: bool = False) -> dict[str, Any]:
        row: dict[str, Any] = {
            "session_id": session.session_id,
            "id": session.session_id,
            "title": session.title,
            "source": session.source,
            "started_at": session.created_at,
            "message_count": len(session.messages),
            "running": session.running,
            "model": session.model,
            "resolved_id": session.session_id,
            "root_title": session.title,
        }
        if picker:
            first_prompt = next((m.get("text", "") for m in session.messages if m.get("role") == "user"), "")
            last_reply = next(
                (m.get("text", "") for m in reversed(session.messages) if m.get("role") == "assistant"), ""
            )
            row.update(
                {
                    "preview": (first_prompt or "")[:200],
                    "last_reply": (last_reply or "")[:200],
                    "cwd": session.info.get("cwd"),
                    "workspace": session.info.get("cwd"),
                    "git_branch": None,
                    "last_active_at": session.last_active_at,
                    "pinned": False,
                }
            )
        return row

    def _handle(self, session: SessionState) -> dict[str, Any]:
        return {
            "ref": {"profile_id": PROFILE_ID, "session_id": session.session_id},
            "instance_id": self.instance_id,
            "authority_epoch": session.authority_epoch,
            "revision": session.revision,
            "execution_generation": session.execution_generation,
            "execution_state": "running" if session.running else "idle",
        }

    def _events_since(
        self, session: SessionState, last_sequence: int, replay_epoch: str | None
    ) -> dict[str, Any]:
        current_epoch = session.replay_epoch
        latest = session.last_sequence
        open_requests = self._open_requests_entries(session)
        missing = (
            (replay_epoch is not None and replay_epoch != current_epoch)
            or last_sequence > latest
            or last_sequence < session.discarded_through
        )
        if missing:
            return {
                "events": [],
                "latest_seq": latest,
                "last_sequence": latest,
                "epoch": current_epoch,
                "replay_epoch": current_epoch,
                "truncated": True,
                "snapshot_required": True,
                "count": 0,
                "open_requests": open_requests,
            }
        events = [
            json.loads(json.dumps(frame["params"]))
            for frame in session.events
            if frame["params"].get("seq", 0) > last_sequence
        ]
        return {
            "events": events,
            "latest_seq": latest,
            "last_sequence": latest,
            "epoch": current_epoch,
            "replay_epoch": current_epoch,
            "truncated": False,
            "snapshot_required": False,
            "count": len(events),
            "open_requests": open_requests,
        }

    # ------------------------------------------------------------------
    # turn engine
    # ------------------------------------------------------------------
    def _pump_queue(self, session: SessionState) -> None:
        if session.running or session.queue_held or session.deleted or self._stopped or self._resetting:
            return
        while session.queue:
            admission = session.queue.pop(0)
            if admission.status != "queued":
                continue
            session.running = True
            session.execution_state = "running"
            session.execution_generation += 1
            admission.execution_generation = session.execution_generation
            session.interrupt_event = asyncio.Event()
            session.restart_abort = False
            task = asyncio.ensure_future(self._run_turn(session, admission))
            self._tasks.add(task)

            def _done(finished: asyncio.Task) -> None:
                self._tasks.discard(finished)
                if not finished.cancelled():
                    try:
                        finished.exception()
                    except Exception:
                        pass

            task.add_done_callback(_done)
            return
        session.execution_state = "idle"

    async def _sleep_or_interrupt(self, session: SessionState, seconds: float) -> bool:
        if seconds <= 0:
            return session.restart_abort or (
                session.interrupt_event is not None and session.interrupt_event.is_set()
            )
        event = session.interrupt_event
        if event is None:
            await asyncio.sleep(seconds)
            return session.restart_abort
        try:
            await asyncio.wait_for(event.wait(), timeout=seconds)
            return True
        except asyncio.TimeoutError:
            return session.restart_abort

    def _usage(self, prompt_text: str, reply_text: str) -> dict[str, Any]:
        prompt_tokens = max(1, len(prompt_text) // 4)
        completion_tokens = max(1, utf16_units(reply_text) // 4) if reply_text else 0
        return {
            "model": MODEL_ID,
            "input": prompt_tokens,
            "output": completion_tokens,
            "reasoning": 0,
            "prompt": prompt_tokens,
            "completion": completion_tokens,
            "total": prompt_tokens + completion_tokens,
            "calls": 1,
        }

    async def _run_turn(self, session: SessionState, admission: Admission) -> None:
        scenario = self.scenario
        turn = TurnContext(turn_id=_new_id("turn"), admission=admission)
        session.current_turn = turn
        admission.status = "started"
        session.execution_state = "running"
        session.last_active_at = _now()

        turn_id = turn.turn_id
        reply_text = scenario.reply_text
        final_text = ""
        final_status = "complete"
        final_error: str | None = None
        outcome = "completed"
        partial = False
        tool_id = _new_id("tool") if scenario.tool_use else None
        try:
            # User row is committed when the turn starts (even if it is later interrupted).
            session.messages.append(
                {
                    "role": "user",
                    "text": admission.text,
                    "timestamp": _now(),
                    "row_id": session.next_row_id(),
                    "turn_id": turn_id,
                    "display_metadata": {"submission_id": admission.submission_id, "input_id": admission.input_id},
                }
            )
            await self._turn_emit(
                session,
                turn,
                "message.start",
                {
                    "turn_id": turn_id,
                    "user_text": admission.text,
                    "text": admission.text,
                    "display_kind": "message",
                    "display_text": admission.text,
                    "user_submission_id": admission.submission_id or admission.input_id,
                },
            )
            if scenario.start_delay_ms:
                if await self._sleep_or_interrupt(session, scenario.start_delay_ms / 1000.0):
                    raise _TurnInterrupted()
                if session.restart_abort:
                    raise _TurnAborted()

            cancelled_reason: str | None = None
            approved = True
            if scenario.tool_use and tool_id is not None:
                tool_name = (
                    "clarify"
                    if scenario.clarify_mode != "none"
                    else (scenario.tool_name or "terminal")
                )
                tool_args = (
                    {"questions": scenario.clarify_questions}
                    if scenario.clarify_mode != "none"
                    else {"command": scenario.tool_command}
                )
                await self._turn_emit(
                    session,
                    turn,
                    "tool.start",
                    {"tool_id": tool_id, "name": tool_name, "args": tool_args, "preview": tool_name},
                )
                if scenario.approval_mode != "none":
                    result = await self._handle_approval(session, turn, scenario, tool_id)
                    if result["cancelled"]:
                        cancelled_reason = result["reason"]
                    else:
                        approved = result["approved"]
                        choice = result["choice"]
                        await self._turn_emit(
                            session,
                            turn,
                            "tool.complete",
                            {
                                "tool_id": tool_id,
                                "name": tool_name,
                                "args": tool_args,
                                "duration_s": 0.02,
                                "result": {"ok": approved, "choice": choice, "denied": not approved},
                                "summary": "approved" if approved else "denied",
                                "result_text": "ok" if approved else "denied by user",
                            },
                        )
                        if not approved:
                            reply_text = "审批被拒绝，未执行命令。"
                elif scenario.clarify_mode != "none":
                    result = await self._handle_clarify(session, turn, scenario, tool_id)
                    if result["cancelled"]:
                        cancelled_reason = result["reason"]
                    else:
                        answers = result["answers"]
                        await self._turn_emit(
                            session,
                            turn,
                            "tool.complete",
                            {
                                "tool_id": tool_id,
                                "name": tool_name,
                                "args": tool_args,
                                "duration_s": 0.02,
                                "result": {"answers": answers},
                                "summary": "answered",
                                "result_text": json.dumps(answers, ensure_ascii=False),
                            },
                        )
                elif scenario.tool_fail:
                    await self._turn_emit(
                        session,
                        turn,
                        "tool.complete",
                        {
                            "tool_id": tool_id,
                            "name": tool_name,
                            "args": tool_args,
                            "duration_s": 0.01,
                            "result": {"ok": False, "error": "fixture tool failed"},
                            "summary": "failed",
                            "result_text": "Error: fixture tool failed",
                        },
                    )
                else:
                    await self._turn_emit(
                        session,
                        turn,
                        "tool.complete",
                        {
                            "tool_id": tool_id,
                            "name": tool_name,
                            "args": tool_args,
                            "duration_s": 0.01,
                            "result": {"ok": True},
                            "summary": "done",
                            "result_text": "ok",
                        },
                    )

            if session.restart_abort:
                raise _TurnAborted()
            if cancelled_reason is not None:
                final_status = "interrupted"
                final_text = ""
                partial = True
                outcome = "interrupted"
                if cancelled_reason == "timeout":
                    final_error = "approval_timeout" if scenario.approval_mode != "none" else "clarify_timeout"
                elif cancelled_reason == "cancelled":
                    final_error = (
                        "approval_cancelled" if scenario.approval_mode != "none" else "clarify_cancelled"
                    )
                if tool_id is not None:
                    cancel_tool_name = (
                        "clarify" if scenario.clarify_mode != "none" else (scenario.tool_name or "terminal")
                    )
                    await self._turn_emit(
                        session,
                        turn,
                        "tool.complete",
                        {
                            "tool_id": tool_id,
                            "name": cancel_tool_name,
                            "duration_s": 0.01,
                            "result": {"ok": False, "cancelled": True, "reason": cancelled_reason},
                            "summary": cancelled_reason,
                            "result_text": cancelled_reason,
                        },
                    )
                await self._turn_emit(
                    session,
                    turn,
                    "message.complete",
                    {
                        "text": "",
                        "usage": self._usage(admission.text, ""),
                        "status": "interrupted",
                        "partial": True,
                        "error": final_error,
                    },
                )
            else:
                streamed = ""
                offset = 0
                chunks = split_chunks(reply_text, scenario.chunk_size)
                interrupted = False
                for chunk in chunks:
                    if scenario.chunk_delay_ms:
                        await self._sleep_or_interrupt(session, scenario.chunk_delay_ms / 1000.0)
                    if session.restart_abort:
                        raise _TurnAborted()
                    if session.interrupt_event is not None and session.interrupt_event.is_set():
                        interrupted = True
                        break
                    await self._turn_emit(
                        session,
                        turn,
                        "message.delta",
                        {
                            "text": chunk,
                            "turn_id": turn_id,
                            "segment": 0,
                            "offset": offset,
                        },
                    )
                    streamed += chunk
                    offset += utf16_units(chunk)
                if interrupted:
                    final_status = "interrupted"
                    final_text = streamed
                    partial = True
                    outcome = "interrupted"
                    await self._turn_emit(
                        session,
                        turn,
                        "message.complete",
                        {
                            "text": streamed,
                            "usage": self._usage(admission.text, streamed),
                            "status": "interrupted",
                            "partial": True,
                            "paused": bool(turn.pause_on_interrupt),
                            "error": None,
                        },
                    )
                else:
                    final_status = "complete"
                    final_text = reply_text
                    await self._turn_emit(
                        session,
                        turn,
                        "message.complete",
                        {
                            "text": reply_text,
                            "usage": self._usage(admission.text, reply_text),
                            "status": "complete",
                            "partial": False,
                            "persisted_turn": {"turn_id": turn_id},
                        },
                    )
        except _TurnInterrupted:
            final_status = "interrupted"
            final_text = ""
            partial = True
            outcome = "interrupted"
            await self._safe_emit_complete(
                session,
                turn,
                {
                    "text": "",
                    "usage": self._usage(admission.text, ""),
                    "status": "interrupted",
                    "partial": True,
                    "paused": bool(turn.pause_on_interrupt),
                    "error": None,
                },
            )
        except _TurnAborted:
            outcome = "interrupted"
            final_status = "interrupted"
        except asyncio.CancelledError:
            # Fixture reset/stop: clean up state without emitting.
            outcome = "cancelled"
            final_status = "cancelled"
            raise
        except Exception as exc:  # pragma: no cover - defensive
            final_status = "error"
            final_error = "fixture internal error: %s" % exc
            outcome = "error"
            await self._safe_emit_complete(
                session,
                turn,
                {
                    "text": "",
                    "usage": self._usage(admission.text, ""),
                    "status": "error",
                    "error": final_error,
                },
            )
        finally:
            if final_status == "complete":
                session.messages.append(
                    {
                        "role": "assistant",
                        "text": reply_text,
                        "timestamp": _now(),
                        "row_id": session.next_row_id(),
                        "turn_id": turn_id,
                    }
                )
            admission.status = "terminal"
            admission.outcome = outcome
            admission.result = {"status": final_status, "text": final_text, "error": final_error}
            admission.usage = self._usage(admission.text, final_text)
            if admission.outcome == "interrupted":
                admission.terminal_input_ids = [admission.input_id]
            if outcome == "completed":
                admission.terminal_input_ids = [admission.input_id]
            if session.current_turn is turn:
                session.current_turn = None
                session.running = False
                session.execution_state = "idle"
                session.interrupt_event = None
                session.last_active_at = _now()
                self._pump_queue(session)

    async def _safe_emit_complete(
        self, session: SessionState, turn: TurnContext, payload: dict[str, Any]
    ) -> None:
        try:
            await self._turn_emit(session, turn, "message.complete", payload)
        except (_TurnAborted, _TurnInterrupted):
            pass

    async def _handle_approval(
        self, session: SessionState, turn: TurnContext, scenario: ScenarioConfig, tool_id: str
    ) -> dict[str, Any]:
        self._prompt_seq += 1
        prompt_id = "req-%d" % self._prompt_seq
        timeout_s = max(1, int(scenario.approval_timeout_ms // 1000)) if scenario.approval_mode != "hold" else 300
        created = _now()
        deadline = created + (scenario.approval_timeout_ms if scenario.approval_mode == "timeout" else timeout_s * 1000) / 1000.0
        params: dict[str, Any] = {
            "session_id": session.session_id,
            "execution_generation": session.execution_generation,
            "prompt_id": prompt_id,
            "request_id": prompt_id,
            "command": scenario.tool_command,
            "description": "Fixture approval request: %s" % scenario.tool_command,
            "choices": list(_APPROVAL_CHOICES),
            "kind": "command",
            "tool_name": scenario.tool_name,
            "tool_id": tool_id,
            "timeout_s": timeout_s,
        }
        request = self._new_open_request(session, "approval", params, prompt_id, list(_APPROVAL_CHOICES), created, deadline)
        self._register_open_request(session, request)
        await self._send_open_request(session, request)
        status, value = await self._wait_open_request(
            session,
            request,
            scenario=scenario,
            interrupt_event=session.interrupt_event,
            mode=scenario.approval_mode,
            cancel_ms=scenario.approval_cancel_ms,
            timeout_ms=scenario.approval_timeout_ms,
        )
        if status == "cancelled":
            return {"cancelled": True, "reason": value}
        choice = value.get("choice") if isinstance(value, dict) else None
        if choice not in _APPROVAL_CHOICES:
            choice = "deny"
        return {"cancelled": False, "choice": choice, "approved": choice != "deny"}

    async def _handle_clarify(
        self, session: SessionState, turn: TurnContext, scenario: ScenarioConfig, tool_id: str
    ) -> dict[str, Any]:
        self._prompt_seq += 1
        prompt_id = "req-%d" % self._prompt_seq
        timeout_s = max(1, int(scenario.clarify_timeout_ms // 1000)) if scenario.clarify_mode != "hold" else 300
        created = _now()
        deadline = created + (scenario.clarify_timeout_ms if scenario.clarify_mode == "timeout" else timeout_s * 1000) / 1000.0
        questions = [dict(question) for question in scenario.clarify_questions]
        params: dict[str, Any] = {
            "session_id": session.session_id,
            "execution_generation": session.execution_generation,
            "prompt_id": prompt_id,
            "request_id": prompt_id,
            "questions": questions,
            "tool_id": tool_id,
            "timeout_s": timeout_s,
        }
        first_choices = list(questions[0].get("choices") or []) if questions else []
        request = self._new_open_request(
            session, "clarify", params, prompt_id, first_choices, created, deadline
        )
        request.locks = {}
        self._register_open_request(session, request)
        await self._send_open_request(session, request)
        status, value = await self._wait_open_request(
            session,
            request,
            scenario=scenario,
            interrupt_event=session.interrupt_event,
            mode=scenario.clarify_mode,
            cancel_ms=scenario.clarify_cancel_ms,
            timeout_ms=scenario.clarify_timeout_ms,
        )
        if status == "cancelled":
            return {"cancelled": True, "reason": value}
        answers = value.get("answers") if isinstance(value, dict) else None
        if not isinstance(answers, dict):
            answers = {}
        return {"cancelled": False, "answers": answers}

    def _new_open_request(
        self,
        session: SessionState,
        method: str,
        params: dict[str, Any],
        prompt_id: str,
        choices: list[str],
        created_at: float,
        deadline_at: float | None,
    ) -> OpenRequest:
        self._request_seq += 1
        request_id = "srq-%d" % self._request_seq
        return OpenRequest(
            id=request_id,
            method=method,
            params=params,
            session_id=session.session_id,
            prompt_id=prompt_id,
            execution_generation=session.execution_generation,
            future=asyncio.get_running_loop().create_future(),
            choices=choices,
            kind=method,
            created_at=created_at,
            deadline_at=deadline_at,
        )

    # ------------------------------------------------------------------
    # JSON-RPC: session methods
    # ------------------------------------------------------------------
    async def rpc_ping(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        return {"pong": True}

    async def rpc_config_get(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        return {"config": {"model": {"default": MODEL_ID, "provider": "fixture"}}, "profile_id": PROFILE_ID}

    async def rpc_runtime_describe(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        return {
            "instance_id": self.instance_id,
            "profile_id": PROFILE_ID,
            "authority_epoch": self.authority_epoch,
            "capabilities": list(CANONICAL_CAPABILITIES),
            "session_create": {
                "sources": list(SESSION_CREATE_SOURCES),
                "parameters": list(SESSION_CREATE_PARAMETERS),
            },
            "skin": SKIN,
        }

    async def rpc_gateway_capabilities(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        return {
            "server_requests": list(SERVER_REQUEST_METHODS),
            "resumed_handshake": bool(self.scenario.resumed_handshake),
            "change_events": True,
            "skin_etag": "fixture-skin-v1",
        }

    async def rpc_client_capabilities(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        result = self._apply_client_capabilities(conn, params)
        return result

    def _capabilities_result(self, conn: Connection) -> dict[str, Any]:
        return {
            "server_requests": list(SERVER_REQUEST_METHODS),
            "declines_not_shown": False,
            "canonical_clarify_batch": True,
            "client_activity": True,
            "client_activity_connection": True,
            "project_sessions_paging": False,
            "device_bridge": False,
            "device_bridge_profiles": False,
            "device_bridge_connections": False,
            "device_bridge_allowlist": False,
        }

    def _apply_client_capabilities(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(params, dict):
            raise RpcFault(-32602, "invalid params", {"reason": "params_not_object"})
        server_requests = params.get("server_requests")
        if server_requests is not None and not isinstance(server_requests, bool):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "server_requests"})
        if server_requests is not None:
            conn.server_requests_capable = bool(server_requests)
        client = params.get("client")
        if client is not None:
            if not isinstance(client, dict) or not isinstance(client.get("name"), str) or not client.get("name"):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "client"})
            unknown = set(client) - {"name", "version", "kind"}
            if unknown:
                raise RpcFault(4001, "invalid_params", {"reason": "unknown_client_key", "fields": sorted(unknown)})
            conn.client_label = dict(client)
        return self._capabilities_result(conn)

    async def rpc_client_activity(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        sessions = params.get("sessions", [])
        if not isinstance(sessions, list) or len(sessions) > 16:
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "sessions"})
        return {}

    async def rpc_client_hello(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        if not self.scenario.resumed_handshake:
            raise RpcFault(-32601, "Method not found", {"reason": "resumed_handshake_unsupported"})
        capabilities = params.get("capabilities")
        if capabilities is not None:
            if not isinstance(capabilities, dict):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "capabilities"})
            self._apply_client_capabilities(conn, capabilities)
        watermarks = params.get("watermarks") or {}
        session_epochs = params.get("session_epochs") or {}
        if not isinstance(watermarks, dict) or not isinstance(session_epochs, dict):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "watermarks"})
        if len(watermarks) > 256:
            raise RpcFault(4001, "invalid_params", {"reason": "too_many_sessions", "max": 256})
        per_session: list[dict[str, Any]] = []
        open_requests: list[dict[str, Any]] = []
        seen_request_ids: set[str] = set()
        for session_id, watermark in watermarks.items():
            if not isinstance(session_id, str) or isinstance(watermark, bool) or not isinstance(watermark, int):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_watermark"})
            session = self.sessions.get(session_id)
            if session is None or session.deleted:
                per_session.append(
                    {
                        "session_id": session_id,
                        "error": "not_found",
                        "events": [],
                        "latest_seq": 0,
                        "last_sequence": 0,
                        "epoch": "",
                        "replay_epoch": "",
                        "truncated": False,
                        "snapshot_required": True,
                        "count": 0,
                        "open_requests": None,
                    }
                )
                continue
            epoch = session_epochs.get(session_id)
            window = self._events_since(session, int(watermark), epoch if isinstance(epoch, str) else None)
            window["open_requests"] = None
            entry = {"session_id": session_id, **window, "error": None}
            per_session.append(entry)
            for request in session.open_requests.values():
                if request.id not in seen_request_ids:
                    seen_request_ids.add(request.id)
                    open_requests.append(request.entry())
        return {
            "capabilities_result": self._capabilities_result(conn),
            "skin_etag": "fixture-skin-v1",
            "per_session_replay": per_session,
            "open_requests": open_requests,
        }

    async def rpc_session_create(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        request_id = params.get("request_id")
        if request_id is not None and not isinstance(request_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "request_id"})
        if request_id and request_id in self._create_requests:
            existing = self.sessions.get(self._create_requests[request_id])
            if existing is not None and not existing.deleted:
                subscription_id = conn.subscriptions.get(existing.session_id) or self._attach_connection(conn, existing)
                return self._snapshot(existing, subscription_id)
        source = params.get("source", "cli")
        if not isinstance(source, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "source"})
        source = SOURCE_ALIASES.get(source, source)
        if source not in SESSION_CREATE_SOURCES:
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_source", "field": "source", "value": source})
        title = params.get("title")
        if title is not None and not isinstance(title, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "title"})
        model = params.get("model") if isinstance(params.get("model"), str) else MODEL_ID
        cwd = params.get("cwd") if isinstance(params.get("cwd"), str) else "/fixture/workspace"
        hidden = bool(params.get("hidden", False))
        client = params.get("client")
        if client is not None and not isinstance(client, dict):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "client"})
        session = SessionState(
            session_id=_new_id("sess"),
            stored_session_id="",
            title=title or "New Session",
            source=source,
            created_at=_now(),
            model=model,
            authority_epoch=self.authority_epoch,
            hidden=hidden,
        )
        session.stored_session_id = session.session_id
        session.info = {
            "desktop_protocol": "hermes-gateway-v1",
            "source": source,
            "model": model,
            "provider": params.get("provider") if isinstance(params.get("provider"), str) else "fixture",
            "lazy": False,
            "profile_id": PROFILE_ID,
            "profile_name": PROFILE_ID,
            "cwd": cwd,
            "client": dict(client) if client is not None else None,
            "title": session.title,
            "archived": False,
            "started_at": session.created_at,
            "last_active_at": session.last_active_at,
            "reasoning_effort": params.get("reasoning") if isinstance(params.get("reasoning"), str) else None,
        }
        self.sessions[session.session_id] = session
        if request_id:
            self._create_requests[request_id] = session.session_id
        subscription_id = self._attach_connection(conn, session)
        await self._global_emit(
            "sessions.changed", {"profile_id": PROFILE_ID, "session_id": session.session_id, "change": "created"}
        )
        return self._snapshot(session, subscription_id)

    async def rpc_session_resume(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        subscription_id = self._attach_connection(conn, session)
        session.last_active_at = _now()
        return self._snapshot(session, subscription_id)

    async def rpc_session_detach(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        subscription_id = params.get("subscription_id")
        if not isinstance(subscription_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "subscription_id"})
        detached = conn.subscriptions.get(session.session_id) == subscription_id
        if detached:
            conn.subscriptions.pop(session.session_id, None)
            session.subscriptions.pop(conn.id, None)
            session.viewers.discard(conn)
        return {"session_id": session.session_id, "subscription_id": subscription_id, "detached": detached}

    async def rpc_session_list(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        scope = params.get("scope", "live")
        if scope not in ("live", "stored"):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "scope"})
        limit = params.get("limit", 200)
        if isinstance(limit, bool) or not isinstance(limit, int) or limit < 1 or limit > 500:
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "limit"})
        include_hidden = bool(params.get("include_hidden", False))
        picker = bool(params.get("picker", False))
        query = params.get("query")
        workspace = params.get("workspace")
        rows: list[dict[str, Any]] = []
        for session in sorted(self.sessions.values(), key=lambda item: item.created_at, reverse=True):
            if session.deleted:
                continue
            if session.hidden and not include_hidden:
                continue
            if scope == "live" and session.archived:
                continue
            if workspace and not str(session.info.get("cwd", "")).startswith(str(workspace)):
                continue
            if query and str(query).lower() not in (session.title + " " + session.session_id).lower():
                continue
            rows.append(self._session_row(session, picker=picker))
        cursor = params.get("cursor")
        offset = 0
        if cursor is not None:
            if scope != "stored":
                raise RpcFault(4001, "invalid_params", {"reason": "cursor_requires_stored_scope"})
            if not isinstance(cursor, str) or not cursor.startswith("offset:"):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_cursor"})
            try:
                offset = int(cursor[len("offset:") :])
            except ValueError:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_cursor"})
            if offset < 0:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_cursor"})
        page = rows[offset : offset + limit]
        next_cursor: str | None = None
        if offset + limit < len(rows):
            next_cursor = "offset:%d" % (offset + limit)
        result: dict[str, Any] = {"sessions": page, "scope": scope}
        if scope == "stored":
            result["next_cursor"] = next_cursor
        return result

    async def rpc_session_transcript(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        limit = params.get("limit", 100)
        if isinstance(limit, bool) or not isinstance(limit, int) or limit < 1 or limit > 500:
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "limit"})
        order = params.get("order", "oldest")
        if order not in ("oldest", "latest"):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "order"})
        cursor = params.get("cursor")
        offset: int | None = None
        if cursor is not None:
            if not isinstance(cursor, str) or not cursor.startswith("offset:"):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_cursor"})
            try:
                offset = int(cursor[len("offset:") :])
            except ValueError:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_cursor"})
        messages = session.messages
        rows: list[dict[str, Any]] = []
        next_cursor: str | None = None
        if order == "oldest":
            start = offset if offset is not None else 0
            if start < 0:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_cursor"})
            selected = messages[start : start + limit]
            for message in selected:
                row = dict(message)
                row["row_kind"] = "message"
                rows.append(row)
            if start + limit < len(messages):
                next_cursor = "offset:%d" % (start + limit)
        else:
            end = offset if offset is not None else len(messages)
            if end < 0 or end > len(messages):
                end = len(messages)
            start = max(0, end - limit)
            for message in messages[start:end]:
                row = dict(message)
                row["row_kind"] = "message"
                rows.append(row)
            if start > 0:
                next_cursor = "offset:%d" % start
        result: dict[str, Any] = {"session_id": session.session_id, "rows": rows, "next_cursor": next_cursor, "reset": False}
        if params.get("subagent_id"):
            result.update({"subagent_id": params.get("subagent_id"), "available": False, "running": False, "child_session_id": None})
        return result

    async def rpc_session_events_since(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        last_sequence = params.get("last_sequence", 0)
        last_seen = params.get("last_seen", 0)
        if isinstance(last_sequence, bool) or not isinstance(last_sequence, int):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "last_sequence"})
        if isinstance(last_seen, bool) or not isinstance(last_seen, int):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "last_seen"})
        cursor = last_sequence if last_sequence else last_seen
        replay_epoch = params.get("replay_epoch")
        if replay_epoch is not None and not isinstance(replay_epoch, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "replay_epoch"})
        window = self._events_since(session, cursor, replay_epoch)
        # Reconnects record the new watermark; a gap means the caller must resume.
        if not window["snapshot_required"]:
            session.last_active_at = _now()
        return window

    async def rpc_session_interrupt(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        generation = params.get("execution_generation")
        if generation is not None:
            if isinstance(generation, bool) or not isinstance(generation, int):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "execution_generation"})
            if session.running and generation != session.execution_generation:
                raise RpcFault(
                    4001,
                    "invalid_params",
                    {
                        "reason": "execution_generation_mismatch",
                        "execution_generation": session.execution_generation,
                        "got": generation,
                    },
                )
        hold_queue = bool(params.get("hold_queue", False))
        resume_flag = bool(params.get("resume", False))
        result = self._handle(session)
        if session.running and session.current_turn is not None:
            session.current_turn.pause_on_interrupt = resume_flag
            if hold_queue:
                session.queue_held = True
                result["hold_stored"] = True
            if session.interrupt_event is not None:
                session.interrupt_event.set()
        result["execution_state"] = (
            "waiting" if session.open_requests and session.running else ("running" if session.running else "idle")
        )
        return result

    async def _correction(
        self, session: SessionState, params: dict[str, Any], kind: str
    ) -> dict[str, Any]:
        text = params.get("text")
        if not isinstance(text, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "text"})
        generation = params.get("execution_generation")
        if generation is not None:
            if isinstance(generation, bool) or not isinstance(generation, int):
                raise RpcFault(-32602, "invalid params", {"reason": "invalid_params", "field": "execution_generation"})
            if session.running and generation != session.execution_generation:
                raise RpcFault(
                    4001,
                    "invalid_params",
                    {
                        "reason": "execution_generation_mismatch",
                        "execution_generation": session.execution_generation,
                        "got": generation,
                    },
                )
        submission_id = _new_id("sub")
        if kind == "steer":
            if not session.running or session.current_turn is None:
                return {
                    "status": "rejected",
                    "text": text,
                    "execution_generation": session.execution_generation,
                    "authority_epoch": session.authority_epoch,
                    "delivered": False,
                }
            session.current_turn.steers.append(text)
            return {
                "status": "queued",
                "text": text,
                "execution_generation": session.execution_generation,
                "authority_epoch": session.authority_epoch,
                "submission_id": submission_id,
            }
        admission = self._enqueue_admission(session, text, submission_id=submission_id, input_id=submission_id)
        self._pump_queue(session)
        return {
            "status": "redirected",
            "text": text,
            "execution_generation": session.execution_generation,
            "authority_epoch": session.authority_epoch,
            "submission_id": admission.submission_id or submission_id,
        }

    async def rpc_session_steer(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        return await self._correction(session, params, "steer")

    async def rpc_session_redirect(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        return await self._correction(session, params, "redirect")

    async def rpc_session_mutate(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session_id = params.get("session_id")
        if not isinstance(session_id, str) or not session_id:
            raise RpcFault(4001, "invalid_params", {"reason": "missing_session_id", "field": "session_id"})
        session = self.sessions.get(session_id)
        if session is None or session.deleted:
            raise RpcFault(4001, "not_found", {"reason": "not_found", "session_id": session_id})
        request_id = params.get("request_id")
        if not isinstance(request_id, str) or not request_id:
            raise RpcFault(4001, "invalid_params", {"reason": "request_id_required", "field": "request_id"})
        if request_id in session.mutation_results:
            return session.mutation_results[request_id]
        if request_id in self._deleted_mutation_results:
            return self._deleted_mutation_results[request_id]
        expected_revision = params.get("expected_revision")
        if isinstance(expected_revision, bool) or not isinstance(expected_revision, int):
            raise RpcFault(4001, "invalid_params", {"reason": "expected_revision_required", "field": "expected_revision"})
        operation = params.get("operation")
        if not isinstance(operation, str) or not operation:
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "operation"})
        payload = params.get("payload", {})
        if not isinstance(payload, dict):
            raise RpcFault(-32602, "invalid params", {"reason": "payload_not_object"})
        if operation not in _MUTATION_OPS:
            raise RpcFault(4001, "invalid_params", {"reason": "unknown_operation", "operation": operation})
        expected_generation = params.get("expected_generation")
        if expected_generation is not None:
            if isinstance(expected_generation, bool) or not isinstance(expected_generation, int):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "expected_generation"})
            if expected_generation != session.execution_generation:
                raise RpcFault(
                    4001,
                    "invalid_params",
                    {
                        "reason": "generation_conflict",
                        "execution_generation": session.execution_generation,
                        "got": expected_generation,
                    },
                )
        if expected_revision != session.revision:
            raise RpcFault(
                4001,
                "invalid_params",
                {"reason": "revision_conflict", "revision": session.revision, "expected_revision": expected_revision},
            )
        result: dict[str, Any]
        if operation == "rename":
            title = payload.get("title")
            if not isinstance(title, str) or not title:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "title"})
            session.title = title
            session.info["title"] = title
            session.revision += 1
            result = {"session_id": session.session_id, "operation": "rename", "revision": session.revision, "title": title}
            session.mutation_results[request_id] = result
            await self._emit(
                session,
                "session.title",
                {"session_id": session.session_id, "stored_session_id": session.stored_session_id, "title": title},
            )
            return result
        if operation == "archive":
            archived = payload.get("archived", True)
            if not isinstance(archived, bool):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "archived"})
            session.archived = archived
            session.info["archived"] = archived
            session.revision += 1
            result = {
                "session_id": session.session_id,
                "operation": "archive",
                "revision": session.revision,
                "archived": archived,
            }
            session.mutation_results[request_id] = result
            await self._global_emit(
                "sessions.changed", {"profile_id": PROFILE_ID, "session_id": session.session_id, "change": "archived"}
            )
            return result
        if operation == "sidebar":
            pinned = bool(payload.get("pinned", False))
            session.revision += 1
            result = {
                "session_id": session.session_id,
                "operation": "sidebar",
                "revision": session.revision,
                "pinned": pinned,
            }
            session.mutation_results[request_id] = result
            return result
        if operation == "model":
            model = payload.get("model")
            if not isinstance(model, str) or not model:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "model"})
            session.model = model
            session.info["model"] = model
            if isinstance(payload.get("provider"), str):
                session.provider = payload["provider"]
                session.info["provider"] = payload["provider"]
            session.revision += 1
            result = {"session_id": session.session_id, "operation": "model", "revision": session.revision, "model": model}
            session.mutation_results[request_id] = result
            return result
        if operation == "reasoning":
            effort = payload.get("effort")
            if not isinstance(effort, str):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "effort"})
            session.info["reasoning_effort"] = effort
            session.revision += 1
            result = {"session_id": session.session_id, "operation": "reasoning", "revision": session.revision, "reasoning_effort": effort}
            session.mutation_results[request_id] = result
            return result
        if operation == "workspace":
            cwd = payload.get("cwd")
            if not isinstance(cwd, str) or not cwd:
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "cwd"})
            session.info["cwd"] = cwd
            session.revision += 1
            result = {"session_id": session.session_id, "operation": "workspace", "revision": session.revision, "cwd": cwd}
            session.mutation_results[request_id] = result
            return result
        if operation == "edit_policy":
            policy = payload.get("policy")
            if policy not in ("ask", "workspace_session", "session"):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "policy"})
            session.info["edit_approval_policy"] = policy
            session.revision += 1
            result = {"session_id": session.session_id, "operation": "edit_policy", "revision": session.revision, "policy": policy}
            session.mutation_results[request_id] = result
            return result
        if operation == "branch":
            new_session = SessionState(
                session_id=_new_id("sess"),
                stored_session_id="",
                title=(session.title + " (branch)")[:200],
                source=session.source,
                created_at=_now(),
                model=session.model,
                authority_epoch=self.authority_epoch,
                messages=[dict(message) for message in session.messages],
                revision=0,
            )
            new_session.stored_session_id = new_session.session_id
            new_session.row_id = session.row_id
            new_session.info = dict(session.info)
            new_session.info["title"] = new_session.title
            new_session.info["started_at"] = new_session.created_at
            self.sessions[new_session.session_id] = new_session
            result = {
                "session_id": session.session_id,
                "operation": "branch",
                "revision": session.revision,
                "branched_session_id": new_session.session_id,
            }
            session.mutation_results[request_id] = result
            return result
        if operation == "delete":
            session.revision += 1
            result = {"session_id": session.session_id, "operation": "delete", "revision": session.revision, "deleted": True}
            self._deleted_mutation_results[request_id] = result
            session.deleted = True
            if session.interrupt_event is not None:
                session.interrupt_event.set()
            session.viewers.clear()
            session.subscriptions.clear()
            self.sessions.pop(session.session_id, None)
            await self._global_emit(
                "sessions.changed", {"profile_id": PROFILE_ID, "session_id": session.session_id, "change": "deleted"}
            )
            return result
        # rewind / reset / compress / import: accepted, revision-fenced; the fixture keeps rows intact.
        session.revision += 1
        result = {
            "session_id": session.session_id,
            "operation": operation,
            "revision": session.revision,
            "status": "ok",
        }
        session.mutation_results[request_id] = result
        return result

    # ------------------------------------------------------------------
    # JSON-RPC: prompt methods
    # ------------------------------------------------------------------
    def _enqueue_admission(
        self,
        session: SessionState,
        text: str,
        *,
        submission_id: str | None = None,
        input_id: str | None = None,
    ) -> Admission:
        self._admission_seq += 1
        session.admission_sequence += 1
        admission = Admission(
            admission_id="adm-%d" % self._admission_seq,
            input_id=input_id or submission_id or _new_id("in"),
            submission_id=submission_id,
            text=text,
            sequence=session.admission_sequence,
            session_id=session.session_id,
        )
        session.admissions[admission.admission_id] = admission
        if submission_id:
            session.submissions[submission_id] = admission.admission_id
        if input_id:
            session.submissions[input_id] = admission.admission_id
        session.queue.append(admission)
        return admission

    async def rpc_prompt_submit(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        text = params.get("text")
        if not isinstance(text, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "text"})
        submission_id = params.get("submission_id")
        input_id = params.get("input_id")
        for field_name, value in (("submission_id", submission_id), ("input_id", input_id)):
            if value is not None and not isinstance(value, str):
                raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": field_name})
        idempotency_key = submission_id or input_id
        if idempotency_key and idempotency_key in session.submissions:
            existing = session.admissions.get(session.submissions[idempotency_key])
            if existing is not None:
                return existing.receipt(session)
        interrupt_admission_id = params.get("interrupt_admission_id")
        if isinstance(interrupt_admission_id, str) and interrupt_admission_id in session.admissions:
            target = session.admissions[interrupt_admission_id]
            if target.status == "queued":
                if target in session.queue:
                    session.queue.remove(target)
                target.status = "terminal"
                target.outcome = "cancelled"
                target.cancelled_input_ids = [target.input_id]
            elif target.status == "started" and session.interrupt_event is not None:
                session.interrupt_event.set()
        if session.queue_held:
            session.queue_held = False
        admission = self._enqueue_admission(
            session, text, submission_id=submission_id, input_id=input_id
        )
        self._pump_queue(session)
        # The receipt reflects the admission right after the pump started it (status stays
        # "queued" until the turn task runs, matching the canonical receipt shape).
        return admission.receipt(session)

    async def rpc_prompt_cancel(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        ids: list[str] = []
        for key in ("admission_id", "input_id"):
            value = params.get(key)
            if value is not None:
                if not isinstance(value, str):
                    raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": key})
                ids.append(value)
        for key in ("admission_ids", "input_ids"):
            value = params.get(key)
            if value is not None:
                if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
                    raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": key})
                ids.extend(value)
        targets: list[Admission] = []
        if not ids:
            targets = [adm for adm in session.queue if adm.status == "queued"]
            if session.current_turn is not None:
                running = session.admissions.get(session.current_turn.admission.admission_id)
                if running is not None:
                    targets.append(running)
        else:
            for identifier in ids:
                admission = session.admissions.get(identifier)
                if admission is None:
                    admission_id = session.submissions.get(identifier)
                    admission = session.admissions.get(admission_id) if admission_id else None
                if admission is None:
                    raise RpcFault(4001, "not_found", {"reason": "not_found", "admission_id": identifier})
                if admission not in targets:
                    targets.append(admission)
        if not targets:
            raise RpcFault(4001, "not_found", {"reason": "no_admission"})
        running_targets: list[Admission] = []
        for admission in targets:
            if admission.status == "queued":
                if admission in session.queue:
                    session.queue.remove(admission)
                admission.status = "terminal"
                admission.outcome = "cancelled"
                admission.cancelled_input_ids = [admission.input_id]
            elif admission.status == "started":
                running_targets.append(admission)
        if running_targets and session.interrupt_event is not None:
            session.interrupt_event.set()
            # Wait briefly so the caller gets the terminal receipt (upstream returns the current
            # admission status; the fixture makes the outcome deterministic for tests).
            deadline = asyncio.get_running_loop().time() + 2.0
            while any(adm.status != "terminal" for adm in running_targets):
                if asyncio.get_running_loop().time() > deadline:
                    break
                await asyncio.sleep(0.005)
        return targets[0].receipt(session)

    async def rpc_prompt_receipt(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        admission_id = params.get("admission_id")
        if not isinstance(admission_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "admission_id"})
        admission = session.admissions.get(admission_id)
        if admission is None:
            raise RpcFault(4001, "not_found", {"reason": "not_found", "admission_id": admission_id})
        receipt = admission.receipt(session)
        if params.get("include_result") and admission.status == "terminal":
            receipt["result"] = admission.result
            receipt["usage"] = admission.usage
        return receipt

    async def rpc_prompt_resume_queue(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        session.queue_held = False
        self._pump_queue(session)
        return self._handle(session)

    async def rpc_prompt_steer_queued(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        admission_id = params.get("admission_id")
        if not isinstance(admission_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "admission_id"})
        admission = session.admissions.get(admission_id)
        if admission is None:
            raise RpcFault(4001, "not_found", {"reason": "not_found", "admission_id": admission_id})
        if admission.status != "queued":
            raise RpcFault(4001, "admission_started", {"reason": "admission_started", "admission_id": admission_id})
        if admission in session.queue:
            session.queue.remove(admission)
        admission.status = "terminal"
        admission.outcome = "steered"
        admission.terminal_input_ids = [admission.input_id]
        return admission.receipt(session)

    async def rpc_prompt_replace_queued(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        admission_id = params.get("admission_id")
        submission_id = params.get("submission_id")
        text = params.get("text")
        if not isinstance(admission_id, str) or not isinstance(submission_id, str) or not isinstance(text, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params"})
        old = session.admissions.get(admission_id)
        if old is None:
            raise RpcFault(4001, "not_found", {"reason": "not_found", "admission_id": admission_id})
        if old.status != "queued":
            raise RpcFault(4001, "admission_started", {"reason": "admission_started", "admission_id": admission_id})
        if old in session.queue:
            session.queue.remove(old)
        old.status = "terminal"
        old.outcome = "replaced"
        old.cancelled_input_ids = [old.input_id]
        new_admission = self._enqueue_admission(session, text, submission_id=submission_id)
        receipt = new_admission.receipt(session)
        self._pump_queue(session)
        return receipt

    async def rpc_prompt_background(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        text = params.get("text")
        if not isinstance(text, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "text"})
        task_id = _new_id("bg")
        scenario = self.scenario

        async def finish() -> None:
            try:
                await asyncio.sleep(scenario.background_delay_ms / 1000.0)
                await self._emit(session, "background.complete", {"task_id": task_id, "text": scenario.reply_text})
            except asyncio.CancelledError:
                raise
            except Exception:
                pass

        task = asyncio.ensure_future(finish())
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)
        return {"task_id": task_id}

    async def rpc_prompt_btw(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        question = params.get("question") or params.get("text") or ""
        if not isinstance(question, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "question"})
        task_id = _new_id("btw")
        scenario = self.scenario

        async def finish() -> None:
            try:
                await asyncio.sleep(scenario.background_delay_ms / 1000.0)
                await self._emit(
                    session, "btw.complete", {"task_id": task_id, "text": scenario.reply_text, "question": question}
                )
            except asyncio.CancelledError:
                raise
            except Exception:
                pass

        task = asyncio.ensure_future(finish())
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)
        return {"task_id": task_id}

    # ------------------------------------------------------------------
    # JSON-RPC: approvals / clarify / request answers
    # ------------------------------------------------------------------
    def _find_prompt(
        self, session: SessionState, method: str, prompt_id: str | None
    ) -> OpenRequest | None:
        if prompt_id is None:
            return None
        for req in session.open_requests.values():
            if req.method == method and prompt_id in (req.prompt_id, req.id):
                return req
        return None

    async def rpc_approval_pending(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        approvals: list[dict[str, Any]] = []
        for req in session.open_requests.values():
            if req.method != "approval":
                continue
            p = req.params
            approvals.append(
                {
                    "request_id": p.get("request_id", req.prompt_id),
                    "prompt_id": req.prompt_id,
                    "command": p.get("command", ""),
                    "description": p.get("description", ""),
                    "choices": list(req.choices),
                    "tool_name": p.get("tool_name"),
                    "kind": p.get("kind", "command"),
                    "session_id": session.session_id,
                    "execution_generation": req.execution_generation,
                    "timeout_s": p.get("timeout_s"),
                }
            )
        return {"approvals": approvals}

    async def rpc_approval_received(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        request_id = params.get("request_id")
        if not isinstance(request_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "request_id"})
        for req in session.open_requests.values():
            if req.method == "approval" and request_id in (req.prompt_id, req.params.get("request_id")):
                return {"acknowledged": True}
        return {"acknowledged": False}

    async def rpc_approval_save_rule(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        return {"ok": True, "saved": True}

    async def rpc_approval_respond(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        prompt_id = params.get("prompt_id") or params.get("request_id")
        if not isinstance(prompt_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "prompt_id"})
        choice = params.get("choice")
        if choice not in _APPROVAL_CHOICES:
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_choice", "field": "choice"})
        req = self._find_prompt(session, "approval", prompt_id)
        if req is None:
            if prompt_id in session.resolved_prompt_ids or prompt_id in session.resolved_request_ids:
                return {"status": "already_resolved", "prompt_id": prompt_id}
            raise RpcFault(4001, "not_found", {"reason": "prompt_not_found", "prompt_id": prompt_id})
        generation = params.get("execution_generation")
        if generation is not None and generation != req.execution_generation:
            raise RpcFault(
                4001,
                "invalid_params",
                {
                    "reason": "execution_generation_mismatch",
                    "execution_generation": req.execution_generation,
                    "got": generation,
                },
            )
        result: dict[str, Any] = {"choice": choice}
        if "include" in params:
            result["include"] = params["include"]
        if "all" in params:
            result["all"] = params["all"]
        if "reason" in params:
            result["reason"] = params["reason"]
        self._resolve_open_request(session, req, result)
        return {"status": "resolved", "prompt_id": prompt_id}

    async def rpc_clarify_respond(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        session = self._session_or_fault(params)
        prompt_id = params.get("prompt_id") or params.get("request_id")
        if not isinstance(prompt_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params", "field": "prompt_id"})
        req = self._find_prompt(session, "clarify", prompt_id)
        if req is None:
            if prompt_id in session.resolved_prompt_ids or prompt_id in session.resolved_request_ids:
                return {"status": "already_resolved", "prompt_id": prompt_id}
            raise RpcFault(4001, "not_found", {"reason": "prompt_not_found", "prompt_id": prompt_id})
        generation = params.get("execution_generation")
        if generation is not None and generation != req.execution_generation:
            raise RpcFault(
                4001,
                "invalid_params",
                {
                    "reason": "execution_generation_mismatch",
                    "execution_generation": req.execution_generation,
                    "got": generation,
                },
            )
        questions = req.params.get("questions") or []
        qids = [str(question.get("qid")) for question in questions]
        answers: dict[str, Any] = {}
        raw_answers = params.get("answers")
        if isinstance(raw_answers, dict):
            answers = {str(key): value for key, value in raw_answers.items()}
        elif "answer" in params:
            answer = params.get("answer")
            if qids:
                answers[qids[0]] = answer
            else:
                answers["q1"] = answer
        else:
            raise RpcFault(4001, "invalid_params", {"reason": "missing_answer"})
        self._resolve_open_request(session, req, {"answers": answers, "outcome": "submitted"})
        return {"status": "resolved", "prompt_id": prompt_id}

    async def rpc_clarify_lock(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        request_id = params.get("request_id")
        question_id = params.get("question_id")
        if not isinstance(request_id, str) or not isinstance(question_id, str):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params"})
        answer = params.get("answer", "")
        target_session: SessionState | None = None
        target: OpenRequest | None = None
        for session in self.sessions.values():
            for req in session.open_requests.values():
                if req.method == "clarify" and request_id in (req.id, req.prompt_id):
                    target_session = session
                    target = req
                    break
            if target is not None:
                break
        if target is None or target_session is None:
            # Already resolved / timed out: canonical answer is "expired", not an error.
            if any(
                request_id in session.resolved_prompt_ids or request_id in session.resolved_request_ids
                for session in self.sessions.values()
            ):
                return {"status": "expired"}
            raise RpcFault(4001, "not_found", {"reason": "request_not_found", "request_id": request_id})
        target.locks[question_id] = answer
        questions = target.params.get("questions") or []
        qids = [str(question.get("qid")) for question in questions]
        remaining = [qid for qid in qids if qid not in target.locks]
        if not remaining:
            self._resolve_open_request(
                target_session, target, {"answers": dict(target.locks), "outcome": "submitted"}
            )
        return {"status": "ok", "remaining": remaining}

    async def rpc_request_answer(self, conn: Connection, params: dict[str, Any]) -> dict[str, Any]:
        request_id = params.get("id")
        result = params.get("result")
        if not isinstance(request_id, str) or not isinstance(result, dict):
            raise RpcFault(4001, "invalid_params", {"reason": "invalid_params"})
        for session in self.sessions.values():
            req = session.open_requests.get(request_id)
            if req is not None:
                self._resolve_open_request(session, req, result)
                return {"status": "ok"}
        return {"status": "expired"}

    # ------------------------------------------------------------------
    # HTTP (REST + control endpoints)
    # ------------------------------------------------------------------
    async def _handle_http(
        self, request: HttpRequest, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        method = request.method.upper()
        path, query = parse_query(request.target)
        try:
            body = await read_http_body(reader, request.headers)
        except WebSocketProtocolError as exc:
            await write_http_response(writer, 400, {"detail": str(exc)})
            return
        try:
            status, payload, headers = await self._route_http(method, path, query, body, request.headers)
            await write_http_response(writer, status, payload, extra_headers=headers or {})
        except HttpClientError as exc:
            await write_http_response(writer, exc.status, {"detail": exc.detail}, extra_headers=exc.headers or {})

    def _json_body(self, body: bytes) -> Any:
        if not body:
            return None
        try:
            return json.loads(body.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            raise HttpClientError(400, "Request body must be valid JSON.")

    async def _route_http(
        self,
        method: str,
        path: str,
        query: dict[str, str],
        body: bytes,
        headers: dict[str, str],
    ) -> tuple[int, Any, dict[str, str] | None]:
        if path.startswith("/__fixture/"):
            if not self.control_enabled:
                raise HttpClientError(404, "Not Found")
            return await self._route_control(method, path, body)

        if self.auth_required and path.startswith("/api/") and path not in PUBLIC_REST_PATHS:
            if not self._http_authorized(headers):
                raise HttpClientError(401, "Unauthorized", headers={"WWW-Authenticate": "Bearer"})

        # -- public probes --------------------------------------------------
        if path == "/api/health" and method == "GET":
            return (
                200,
                {
                    "ok": True,
                    "version": "0.0.0-hermes-fixture",
                    "displayVersion": "0.0.0-hermes-fixture",
                    "commit": "fixture",
                    "auth_required": bool(self.auth_required),
                },
                None,
            )
        if path == "/api/status" and method == "GET":
            return (
                200,
                {
                    "version": "0.0.0-hermes-fixture",
                    "release_date": "2026-12-25",
                    "gateway_running": True,
                    "gateway_state": "running",
                    "gateway_platforms": {},
                    "gateway_exit_reason": None,
                    "gateway_updated_at": self.started_at,
                    "active_agents": sum(1 for s in self.sessions.values() if s.running),
                    "gateway_busy": any(s.running for s in self.sessions.values()),
                    "gateway_drainable": False,
                    "active_sessions": len(self.sessions),
                    "auth_required": bool(self.auth_required),
                    "auth_providers": ["session-token"],
                    "auth_flows": ["cookie"] if self.auth_required else [],
                    "peer_access": 0,
                    "install_id": "fixture-install",
                    "nous_session_valid": False,
                },
                None,
            )
        if path == "/api/config/defaults" and method == "GET":
            return 200, {"model": MODEL_ID, "provider": "fixture"}, None
        if path == "/api/model/info" and method == "GET":
            return (
                200,
                {
                    "model": MODEL_ID,
                    "provider": "fixture",
                    "auto_context_length": 128000,
                    "config_context_length": None,
                    "effective_context_length": 128000,
                    "capabilities": {"reasoning": True, "tools": True},
                },
                None,
            )
        if path == "/api/dashboard/themes" and method == "GET":
            return 200, {"themes": [{"name": "default", "label": "Default"}]}, None
        if path == "/api/dashboard/plugins" and method == "GET":
            return 200, {"plugins": []}, None
        if path == "/api/auth/providers" and method == "GET":
            return 200, {"providers": ["session-token"]}, None

        # -- auth -----------------------------------------------------------
        if path == "/api/auth/me" and method == "GET":
            return (
                200,
                {
                    "user_id": "fixture-user",
                    "email": "",
                    "display_name": "Fixture Owner",
                    "org_id": "",
                    "provider": "session-token",
                    "expires_at": 0,
                },
                None,
            )
        if path == "/api/auth/ws-ticket" and method == "POST":
            self._ticket_seq += 1
            ticket = "wst_" + secrets.token_urlsafe(24)
            self.tickets[ticket] = _now() + 30.0
            # Opportunistic cleanup keeps the in-memory map bounded.
            now = _now()
            for key in [key for key, expiry in self.tickets.items() if expiry < now]:
                self.tickets.pop(key, None)
            return 200, {"ticket": ticket, "ttl_seconds": 30}, None

        # -- model / skills -------------------------------------------------
        if path == "/api/model/options" and method == "GET":
            return (
                200,
                {
                    "providers": [
                        {
                            "slug": "fixture",
                            "name": "Fixture Provider",
                            "is_current": True,
                            "is_user_defined": False,
                            "authenticated": True,
                            "models": [
                                {"id": MODEL_ID, "name": "Fixture Model", "context_length": 128000},
                                {"id": "fixture-model-fast", "name": "Fixture Model Fast", "context_length": 64000},
                            ],
                        }
                    ],
                    "model": MODEL_ID,
                    "provider": "fixture",
                },
                None,
            )
        if path == "/api/skills" and method == "GET":
            return (
                200,
                [
                    {
                        "name": "fixture-skill",
                        "description": "Deterministic fixture skill entry.",
                        "category": "fixture",
                        "path": "/fixture/skills/fixture-skill",
                        "locked": False,
                        "enabled": True,
                        "usage": 0,
                        "provenance": "bundled",
                    }
                ],
                None,
            )

        # -- cron -----------------------------------------------------------
        if path == "/api/cron/jobs":
            if method == "GET":
                return 200, list(self.cron_jobs), None
            if method == "POST":
                data = self._json_body(body)
                if not isinstance(data, dict):
                    raise HttpClientError(400, "Request body must be a JSON object.")
                job = {
                    "id": _new_id("job"),
                    "job_id": "",
                    "name": data.get("name") if isinstance(data.get("name"), str) else "Fixture Job",
                    "schedule": data.get("schedule") if isinstance(data.get("schedule"), str) else "0 9 * * *",
                    "schedule_display": data.get("schedule") if isinstance(data.get("schedule"), str) else "0 9 * * *",
                    "prompt": data.get("prompt") if isinstance(data.get("prompt"), str) else "",
                    "enabled": True,
                    "paused": False,
                    "state": "active",
                    "deliver": data.get("deliver") if isinstance(data.get("deliver"), str) else "push",
                    "profile": PROFILE_ID,
                    "created_at": _now(),
                    "next_run_at": _now() + 3600,
                }
                job["job_id"] = job["id"]
                self.cron_jobs.append(job)
                return 200, job, None
            raise HttpClientError(405, "Method Not Allowed")
        if path.startswith("/api/cron/jobs/"):
            rest = path[len("/api/cron/jobs/") :]
            if rest.endswith("/runs") and method == "GET":
                job_id = unquote(rest[: -len("/runs")])
                if not any(job["id"] == job_id for job in self.cron_jobs):
                    raise HttpClientError(404, "Job not found")
                return 200, {"runs": []}, None
            job_id = unquote(rest)
            job = next((item for item in self.cron_jobs if item["id"] == job_id), None)
            if job is None:
                raise HttpClientError(404, "Job not found")
            if method == "GET":
                return 200, job, None
            if method == "DELETE":
                self.cron_jobs.remove(job)
                return 200, {"ok": True, "deleted": job_id}, None
            raise HttpClientError(405, "Method Not Allowed")

        # -- mobile connector pair ------------------------------------------
        pair_path = "/api/plugins/hermes-mobile-app-connector/pair"
        if path == pair_path:
            if method == "GET":
                return 200, self._pairing_status(), None
            if method == "POST":
                return 200, self._pair_post(body, headers), None
            if method == "DELETE":
                self.pairing = None
                return 200, self._pairing_status(), None
            raise HttpClientError(405, "Method Not Allowed")

        # -- sessions (REST) ------------------------------------------------
        if path == "/api/sessions" and method == "GET":
            rows = [
                self._session_row(session, picker=True)
                for session in sorted(self.sessions.values(), key=lambda item: item.created_at, reverse=True)
                if not session.deleted
            ]
            return 200, {"sessions": rows}, None
        if path.startswith("/api/sessions/"):
            rest = path[len("/api/sessions/") :]
            if "/" in rest:
                raise HttpClientError(404, "Not Found")
            session_id = unquote(rest)
            session = self.sessions.get(session_id)
            if session is None or session.deleted:
                raise HttpClientError(404, "Session not found")
            if method == "GET":
                return (
                    200,
                    {"session": self._session_row(session, picker=True), "messages": [dict(m) for m in session.messages]},
                    None,
                )
            if method == "PATCH":
                data = self._json_body(body)
                if not isinstance(data, dict):
                    raise HttpClientError(400, "Request body must be a JSON object.")
                return 200, self._session_patch(session, data), None
            raise HttpClientError(405, "Method Not Allowed")

        if path == "/api/sessions" and method == "POST":
            raise HttpClientError(405, "Method Not Allowed")

        raise HttpClientError(404, "Not Found")

    # -- REST helpers ------------------------------------------------------
    def _pairing_status(self) -> dict[str, Any]:
        if not self.pairing:
            return {
                "paired": False,
                "install_id": None,
                "relay_url": None,
                "source": None,
                "notifications_ready": False,
            }
        return {
            "paired": True,
            "install_id": self.pairing["install_id"],
            "relay_url": self.pairing["relay_url"],
            "source": "plugin",
            "notifications_ready": True,
        }

    def _relay_error(self, relay_url: Any) -> str | None:
        if not isinstance(relay_url, str) or not relay_url:
            return "Invalid relay_url. A string is required."
        if any(ord(ch) <= 0x20 or ord(ch) == 0x7F for ch in relay_url):
            return "Invalid relay_url. The push relay URL must not contain spaces, tabs, line breaks or other control characters."
        try:
            parsed = urlsplit(relay_url)
        except ValueError:
            return "Invalid relay_url. The value is not a valid URL."
        if parsed.scheme not in ("http", "https"):
            return "Invalid relay_url. The push relay URL must start with https:// (http:// only for localhost)."
        if parsed.username is not None or parsed.password is not None or "@" in parsed.netloc:
            return "Invalid relay_url. The push relay URL must not carry a user name or password (user:pass@)."
        if parsed.query or parsed.fragment:
            return "Invalid relay_url. The push relay URL must not carry a query string (?) or fragment (#)."
        hostname = parsed.hostname or ""
        if not hostname:
            return "Invalid relay_url. The relay URL must name a host."
        if parsed.scheme == "http" and hostname not in _LOOPBACK_HOSTS:
            return "Invalid relay_url. The push relay URL must start with https:// (http:// only for localhost)."
        try:
            port = parsed.port
        except ValueError:
            return "Invalid relay_url. The push relay URL's port must be a number from 1 to 65535."
        if port is not None and not (1 <= port <= 65535):
            return "Invalid relay_url. The push relay URL's port must be a number from 1 to 65535."
        return None

    def _pair_post(self, body: bytes, headers: dict[str, str]) -> dict[str, Any]:
        content_type = (headers.get("content-type") or "").split(";", 1)[0].strip().lower()
        is_json = content_type == "application/json" or (
            content_type.startswith("application/") and content_type.endswith("+json") and len(content_type) > len("application/+json")
        )
        if not is_json:
            raise HttpClientError(415, "The request body must be JSON sent as Content-Type: application/json.")
        try:
            data = json.loads(body.decode("utf-8")) if body else None
        except (ValueError, UnicodeDecodeError):
            data = None
        if not isinstance(data, dict):
            raise HttpClientError(400, "The request body must be a JSON object.")
        relay_url = data.get("relay_url")
        install_key = data.get("install_key")
        error = self._relay_error(relay_url)
        if error:
            raise HttpClientError(400, error)
        if install_key is not None:
            if not isinstance(install_key, str) or not _INSTALL_KEY_RE.match(install_key):
                raise HttpClientError(
                    400,
                    "Invalid install_key. The install key must be 32 to 256 URL-safe characters (letters, digits, '-' or '_').",
                )
        if self.pairing is not None:
            existing_key = self.pairing["install_key"]
            if install_key is not None and not hmac.compare_digest(install_key.encode(), existing_key.encode()):
                raise HttpClientError(409, "This install is already paired with a different install key.")
            key = existing_key
        else:
            key = install_key or secrets.token_urlsafe(32)
        preview_key = self.pairing["preview_key"] if self.pairing else base64.b64encode(os.urandom(32)).decode("ascii")
        install_id = hashlib.sha256(key.encode("utf-8")).hexdigest()
        self.pairing = {
            "relay_url": relay_url,
            "install_key": key,
            "install_id": install_id,
            "preview_key": preview_key,
        }
        return {
            "install_key": key,
            "install_id": install_id,
            "preview_key": preview_key,
            "relay_url": relay_url,
            "source": "plugin",
            "notifications_ready": True,
        }

    def _session_patch(self, session: SessionState, data: dict[str, Any]) -> dict[str, Any]:
        require_fence = bool(self.scenario.client_upgrade_required)
        request_id = data.get("request_id")
        expected_revision = data.get("expected_revision")
        if require_fence:
            if not isinstance(request_id, str) or not request_id or isinstance(expected_revision, bool) or not isinstance(expected_revision, int):
                raise HttpClientError(409, "client_upgrade_required")
        if isinstance(request_id, str) and request_id in session.mutation_results:
            return dict(session.mutation_results[request_id])
        if expected_revision is not None:
            if isinstance(expected_revision, bool) or not isinstance(expected_revision, int):
                raise HttpClientError(409, "client_upgrade_required")
            if expected_revision != session.revision:
                raise HttpClientError(409, "revision_conflict")
        if "title" in data:
            if not isinstance(data["title"], str) or not data["title"]:
                raise HttpClientError(400, "Invalid title.")
            session.title = data["title"]
            session.info["title"] = session.title
        if "archived" in data:
            if not isinstance(data["archived"], bool):
                raise HttpClientError(400, "Invalid archived.")
            session.archived = data["archived"]
            session.info["archived"] = session.archived
        session.revision += 1
        result = {
            "ok": True,
            "session_id": session.session_id,
            "revision": session.revision,
            "title": session.title,
            "archived": session.archived,
        }
        if isinstance(request_id, str) and request_id:
            session.mutation_results[request_id] = result
        return result

    async def _route_control(
        self, method: str, path: str, body: bytes
    ) -> tuple[int, Any, dict[str, str] | None]:
        if path == "/__fixture/scenario" and method == "GET":
            return 200, {"name": self.scenario.name, "config": self.scenario.to_dict()}, None
        if path == "/__fixture/scenario" and method == "POST":
            data = self._json_body(body)
            if not isinstance(data, dict):
                raise HttpClientError(400, "Request body must be a JSON object.")
            name = data.get("name", self.scenario_name)
            overrides = data.get("overrides")
            if not isinstance(name, str):
                raise HttpClientError(400, "name must be a string")
            if overrides is not None and not isinstance(overrides, dict):
                raise HttpClientError(400, "overrides must be an object")
            try:
                config = self.set_scenario(name, overrides)
            except ValueError as exc:
                raise HttpClientError(400, str(exc))
            return 200, {"name": config.name, "config": config.to_dict()}, None
        if path == "/__fixture/reset" and method == "POST":
            data = self._json_body(body) if body else {}
            if data is None:
                data = {}
            if not isinstance(data, dict):
                raise HttpClientError(400, "Request body must be a JSON object.")
            name = data.get("scenario")
            overrides = data.get("overrides")
            await self.reset(scenario_name=name if isinstance(name, str) else None, overrides=overrides)
            return 200, {"ok": True, "scenario": self.scenario.name, "authority_epoch": self.authority_epoch}, None
        if path == "/__fixture/disconnect" and method == "POST":
            data = self._json_body(body) if body else {}
            if data is None:
                data = {}
            if not isinstance(data, dict):
                raise HttpClientError(400, "Request body must be a JSON object.")
            code = data.get("code", 1011)
            reason = data.get("reason", "fixture: forced disconnect")
            bump = data.get("bump_epoch", True)
            if isinstance(code, bool) or not isinstance(code, int) or not isinstance(reason, str) or not isinstance(bump, bool):
                raise HttpClientError(400, "Invalid disconnect parameters.")
            closed = await self._simulate_disconnect(code, reason, bump)
            return (
                200,
                {
                    "ok": True,
                    "closed": closed,
                    "epoch_bumped": bump,
                    "authority_epoch": self.authority_epoch,
                    "replay_epoch": self.replay_epoch,
                },
                None,
            )
        if path == "/__fixture/state" and method == "GET":
            return (
                200,
                {
                    "scenario": self.scenario.name,
                    "authority_epoch": self.authority_epoch,
                    "replay_epoch": self.replay_epoch,
                    "connections": len(self.connections),
                    "sessions": [
                        {
                            "session_id": session.session_id,
                            "running": session.running,
                            "last_sequence": session.last_sequence,
                            "discarded_through": session.discarded_through,
                            "open_requests": [
                                {"id": req.id, "method": req.method, "prompt_id": req.prompt_id}
                                for req in session.open_requests.values()
                            ],
                        }
                        for session in self.sessions.values()
                    ],
                },
                None,
            )
        raise HttpClientError(404, "Not Found")
