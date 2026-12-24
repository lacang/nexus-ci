"""Shared helpers for the fixture selftest (stdlib unittest only)."""

from __future__ import annotations

import asyncio
import os
import sys
import time
import unittest

PKG_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if PKG_ROOT not in sys.path:
    sys.path.insert(0, PKG_ROOT)

from hermes_gateway_fixture import (  # noqa: E402
    FixtureClient,
    GatewaySimulator,
    RpcError,
    http_request,
)
from hermes_gateway_fixture.client import EventRecord  # noqa: E402
from hermes_gateway_fixture.wsproto import WebSocketClosed  # noqa: E402

TOKEN = "fixture-test-token"


class FixtureTestBase(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.sim = GatewaySimulator(host="127.0.0.1", port=0, token=TOKEN, scenario="normal")
        await self.sim.start()
        self.clients: list[FixtureClient] = []

    async def asyncTearDown(self) -> None:
        for client in self.clients:
            try:
                await client.close()
            except Exception:
                pass
        await self.sim.stop()

    async def connect(self, **kwargs) -> FixtureClient:
        params = {"token": TOKEN}
        params.update(kwargs)
        client = await FixtureClient.connect(self.sim.port, **params)
        self.clients.append(client)
        return client

    async def create_session(self, conn: FixtureClient, **params) -> dict:
        params.setdefault("source", "gui")
        return await conn.call("session.create", params)

    async def wait_until(self, predicate, timeout: float = 10.0, message: str = "condition") -> None:
        deadline = asyncio.get_running_loop().time() + timeout
        while True:
            if predicate():
                return
            if asyncio.get_running_loop().time() > deadline:
                raise AssertionError("timed out waiting for " + message)
            await asyncio.sleep(0.005)

    async def wait_ready(self, client: FixtureClient, timeout: float = 5.0) -> EventRecord:
        await self.wait_until(
            lambda: any(event.type == "gateway.ready" for event in client.events),
            timeout=timeout,
            message="gateway.ready",
        )
        return next(event for event in client.events if event.type == "gateway.ready")

    def events_for(self, client: FixtureClient, session_id: str | None = None, event_type: str | None = None) -> list:
        return [
            event
            for event in client.events
            if (session_id is None or event.session_id == session_id)
            and (event_type is None or event.type == event_type)
        ]

    async def wait_complete(
        self, client: FixtureClient, session_id: str, *, min_count: int = 1, timeout: float = 10.0
    ) -> list:
        await self.wait_until(
            lambda: len(self.events_for(client, session_id, "message.complete")) >= min_count,
            timeout=timeout,
            message="message.complete #%d for %s" % (min_count, session_id),
        )
        return self.events_for(client, session_id)

    async def wait_request(self, client: FixtureClient, method: str, *, index: int = 0, timeout: float = 10.0) -> dict:
        await self.wait_until(
            lambda: len([r for r in client.server_requests if r.get("method") == method]) > index,
            timeout=timeout,
            message="server request %s #%d" % (method, index),
        )
        matches = [r for r in client.server_requests if r.get("method") == method]
        return matches[index]

    async def wait_turn(self, client: FixtureClient, sid: str, text: str, *, min_count: int = 1, timeout: float = 10.0) -> list:
        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.start")) >= min_count,
            timeout=timeout,
            message="message.start #%d" % min_count,
        )
        events = await self.wait_complete(client, sid, min_count=min_count, timeout=timeout)
        return events

    async def control_state(self) -> dict:
        response = await http_request(self.sim.port, "GET", "/__fixture/state")
        self.assertEqual(response.status, 200, response.body)
        return response.json()

    async def set_scenario_http(self, name: str, overrides: dict | None = None):
        body = {"name": name}
        if overrides is not None:
            body["overrides"] = overrides
        return await http_request(self.sim.port, "POST", "/__fixture/scenario", body=body)


# Small utility re-exported for tests that need a stable deadline.
def utc_now() -> float:
    return time.time()
