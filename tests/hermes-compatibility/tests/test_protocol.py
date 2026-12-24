"""WebSocket / JSON-RPC / session / approval / replay selftest for the gateway fixture."""

from __future__ import annotations

import asyncio
import time
import unittest

from fixture_base import FixtureTestBase, TOKEN

from hermes_gateway_fixture import FixtureClient, RpcError, http_request
from hermes_gateway_fixture.wsproto import WebSocketClosed

RECONNECT_TEXT = "重连回放测试：断开后可用 session.events.since 补齐这段输出。"
CONCURRENT_TEXT = "并发会话各自独立，输出不会串帧。"


class WsBasicsTest(FixtureTestBase):
    async def test_ready_subprotocol_and_auth_failures(self) -> None:
        client = await self.connect()
        ready = await self.wait_ready(client)
        self.assertEqual(client.selected_subprotocol, "hermes-gateway-v1")
        payload = ready.payload
        self.assertTrue(payload["session_authority"])
        self.assertTrue(payload["resumed_handshake"])
        self.assertTrue(payload["heartbeat"])
        self.assertTrue(payload["change_events"])
        self.assertEqual(payload["skin"]["name"], "fixture")
        self.assertIsInstance(payload["replay_epoch"], str)
        self.assertTrue(payload["replay_epoch"])
        self.assertNotIn("session_id", ready.raw)
        self.assertNotIn("seq", ready.raw)

        # No token / wrong token / wrong ticket => handshake succeeds, socket closes 4401.
        cases = [
            {"token": None},
            {"token": "definitely-wrong"},
            {"ticket": "no-such-ticket"},
        ]
        for kwargs in cases:
            bad = await FixtureClient.connect(self.sim.port, **kwargs)
            code = await bad.wait_closed(timeout=5)
            self.assertEqual(code, 4401, kwargs)
            await bad.close()

    async def test_ticket_auth_one_time_and_subprotocol_form(self) -> None:
        port = self.sim.port
        no_auth = await http_request(port, "POST", "/api/auth/ws-ticket")
        self.assertEqual(no_auth.status, 401)
        self.assertEqual(no_auth.json()["detail"], "Unauthorized")

        minted = await http_request(port, "POST", "/api/auth/ws-ticket", token=TOKEN)
        self.assertEqual(minted.status, 200, minted.body)
        body = minted.json()
        self.assertIsInstance(body["ticket"], str)
        self.assertEqual(body["ttl_seconds"], 30)

        client = await self.connect(token=None, ticket=body["ticket"])
        await self.wait_ready(client)
        await client.close()

        # One-time: the same ticket cannot open a second socket.
        reuse = await FixtureClient.connect(port, ticket=body["ticket"])
        self.assertEqual(await reuse.wait_closed(timeout=5), 4401)
        await reuse.close()

        # Subprotocol form: hermes-gateway-ticket.<ticket> next to hermes-gateway-v1.
        minted2 = await http_request(port, "POST", "/api/auth/ws-ticket", token=TOKEN)
        ticket2 = minted2.json()["ticket"]
        sub = await self.connect(
            token=None, subprotocols=["hermes-gateway-v1", "hermes-gateway-ticket." + ticket2]
        )
        await self.wait_ready(sub)
        self.assertEqual(sub.selected_subprotocol, "hermes-gateway-v1")
        await sub.close()

    async def test_jsonrpc_errors_and_discovery_methods(self) -> None:
        client = await self.connect()
        await self.wait_ready(client)

        err = await client.call_error("no.such.method", {})
        self.assertEqual(err.code, -32601)
        self.assertIn("not found", err.message.lower())

        # Raw malformed / invalid frames land as JSON-RPC error responses.
        await client.ws.send_text("{this is not json\n")
        await client.ws.send_text("[1, 2, 3]\n")
        await client.ws.send_text('{"jsonrpc":"2.0","id":777,"method":"x","params":[1,2]}\n')
        await self.wait_until(
            lambda: len(client.late_responses) >= 3, timeout=3, message="misuse error responses"
        )
        errors = [item.get("error", {}) for item in client.late_responses if "error" in item]
        codes = [error.get("code") for error in errors]
        self.assertIn(-32700, codes)
        self.assertIn(-32600, codes)
        self.assertIn(-32602, codes)
        by_id = {item.get("id"): item.get("error") for item in client.late_responses if "error" in item}
        self.assertEqual(by_id[777]["code"], -32602)
        self.assertEqual(next(error for error in errors if error["code"] == -32700)["message"], "parse error")
        self.assertEqual(next(error for error in errors if error["code"] == -32600)["message"], "invalid request")

        ping = await client.call("gateway.ping", {})
        self.assertEqual(ping, {"ok": True})
        self.assertEqual(await client.call("ping", {}), {"pong": True})

        described = await client.call("runtime.describe", {})
        self.assertEqual(described["profile_id"], "default")
        self.assertEqual(described["instance_id"], "fixture-instance")
        self.assertGreaterEqual(len(described["capabilities"]), 14)
        for capability in (
            "durable-admission-v1",
            "event-replay-v1",
            "session-client-v1",
            "session-list-cursor-v1",
            "client-identity-v1",
            "client-activity-v1",
        ):
            self.assertIn(capability, described["capabilities"])
        self.assertIn("gui", described["session_create"]["sources"])
        self.assertNotIn("mobile", described["session_create"]["sources"])  # kind is client-declared, not a source
        self.assertIn("client", described["session_create"]["parameters"])
        self.assertEqual(described["skin"]["name"], "fixture")

        caps = await client.call(
            "client.capabilities",
            {"server_requests": True, "client": {"name": "nexus-ios", "version": "0.1", "kind": "mobile"}},
        )
        self.assertIn("approval", caps["server_requests"])
        self.assertIn("clarify", caps["server_requests"])
        self.assertTrue(caps["canonical_clarify_batch"])

        gateway_caps = await client.call("gateway.capabilities", {})
        self.assertTrue(gateway_caps["resumed_handshake"])
        self.assertIn("approval", gateway_caps["server_requests"])

    async def test_client_hello_fold_and_session_epochs(self) -> None:
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client, title="hello")
        sid = session["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "hi"})
        turn = await self.wait_complete(client, sid)
        latest = max(event.seq for event in turn)

        hello = await client.call(
            "client.hello",
            {
                "capabilities": {"server_requests": True},
                "watermarks": {sid: latest - 2, "missing-session": 4},
                "session_epochs": {sid: session["replay_epoch"]},
                "replay_epoch": "ignored-legacy-epoch",
            },
        )
        self.assertIn("capabilities_result", hello)
        self.assertTrue(hello["capabilities_result"]["canonical_clarify_batch"])
        replay = {entry["session_id"]: entry for entry in hello["per_session_replay"]}
        self.assertIn(sid, replay)
        self.assertEqual(replay[sid]["count"], 2)
        self.assertFalse(replay[sid]["snapshot_required"])
        self.assertIsNone(replay[sid]["open_requests"])
        self.assertEqual(replay[sid]["error"], None)
        self.assertEqual(replay["missing-session"]["error"], "not_found")
        self.assertEqual(hello["open_requests"], [])

        stale = await client.call(
            "client.hello", {"watermarks": {sid: 1}, "session_epochs": {sid: "stale-epoch"}}
        )
        self.assertTrue(stale["per_session_replay"][0]["snapshot_required"])
        self.assertTrue(stale["per_session_replay"][0]["truncated"])

    async def test_hello_unsupported_when_resumed_handshake_false(self) -> None:
        self.sim.set_scenario("normal", {"resumed_handshake": False})
        client = await self.connect()
        ready = await self.wait_ready(client)
        self.assertFalse(ready.payload["resumed_handshake"])
        err = await client.call_error("client.hello", {"watermarks": {}})
        self.assertEqual(err.code, -32601)
        caps = await client.call("gateway.capabilities", {})
        self.assertFalse(caps["resumed_handshake"])


class SessionLifecycleTest(FixtureTestBase):
    async def test_create_submit_transcript_mutate_detach(self) -> None:
        client = await self.connect()
        await self.wait_ready(client)

        snapshot = await self.create_session(
            client,
            request_id="create-1",
            source="webui",
            title="测试会话",
            client={"name": "nexus-ios", "version": "0.1", "kind": "mobile"},
        )
        sid = snapshot["session_id"]
        for key in (
            "session_id",
            "stored_session_id",
            "messages",
            "message_count",
            "running",
            "authority_epoch",
            "replay_epoch",
            "last_sequence",
            "subscription_id",
            "revision",
            "execution_generation",
            "pending",
            "prompts",
            "info",
            "open_requests",
        ):
            self.assertIn(key, snapshot)
        self.assertEqual(snapshot["stored_session_id"], sid)
        self.assertEqual(snapshot["messages"], [])
        self.assertFalse(snapshot["running"])
        self.assertEqual(snapshot["info"]["desktop_protocol"], "hermes-gateway-v1")
        self.assertEqual(snapshot["info"]["source"], "gui")  # webui alias
        self.assertEqual(snapshot["info"]["client"]["kind"], "mobile")
        self.assertEqual(snapshot["open_requests"], [])
        self.assertEqual(snapshot["pending"], [])

        # request_id idempotency: same create returns the same session, no duplicate row.
        retry = await self.create_session(client, request_id="create-1", source="gui")
        self.assertEqual(retry["session_id"], sid)
        listed = await client.call("session.list", {"scope": "live"})
        self.assertEqual([row["session_id"] for row in listed["sessions"]].count(sid), 1)

        empty_transcript = await client.call("session.transcript", {"session_id": sid})
        self.assertEqual(empty_transcript["rows"], [])
        self.assertIsNone(empty_transcript["next_cursor"])

        receipt = await client.call(
            "prompt.submit", {"session_id": sid, "text": "你好", "submission_id": "sub-1"}
        )
        self.assertEqual(receipt["ref"], {"profile_id": "default", "session_id": sid})
        self.assertEqual(receipt["status"], "queued")
        self.assertIsNone(receipt["outcome"])
        self.assertEqual(receipt["execution_generation"], 1)
        admission_id = receipt["admission_id"]

        events = await self.wait_complete(client, sid)
        types = [event.type for event in events]
        self.assertEqual(types[0], "message.start")
        self.assertEqual(types[-1], "message.complete")
        self.assertTrue(all(kind == "message.delta" for kind in types[1:-1]))
        self.assertGreaterEqual(len(types), 3)
        run_id = events[0].payload["turn_id"]
        self.assertEqual(events[0].payload["user_text"], "你好")
        reconstructed = "".join(event.payload["text"] for event in events if event.type == "message.delta")
        complete = events[-1].payload
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(complete["text"], reconstructed)
        self.assertEqual(complete["text"], "你好，我是 Nexus Hermes 协议夹具。")
        self.assertFalse(complete["partial"])
        self.assertGreater(complete["usage"]["total"], 0)

        seqs = [event.seq for event in events]
        self.assertEqual(seqs, sorted(seqs))
        self.assertEqual(len(set(seqs)), len(seqs))
        offsets = [event.payload["offset"] for event in events if event.type == "message.delta"]
        self.assertEqual(offsets[0], 0)
        running_offset = 0
        for event in events:
            if event.type == "message.delta":
                self.assertEqual(event.payload["turn_id"], run_id)
                self.assertEqual(event.payload["segment"], 0)
                self.assertEqual(event.payload["offset"], running_offset)
                running_offset += len(event.payload["text"].encode("utf-16-le")) // 2
        self.assertEqual(running_offset, len(complete["text"].encode("utf-16-le")) // 2)

        # Idempotent submit with the same submission_id does not start a second turn.
        duplicate = await client.call(
            "prompt.submit", {"session_id": sid, "text": "你好", "submission_id": "sub-1"}
        )
        self.assertEqual(duplicate["admission_id"], admission_id)
        await asyncio.sleep(0.1)
        self.assertEqual(len(self.events_for(client, sid, "message.start")), 1)

        receipt_now = await client.call(
            "prompt.receipt", {"session_id": sid, "admission_id": admission_id, "include_result": True}
        )
        self.assertEqual(receipt_now["status"], "terminal")
        self.assertEqual(receipt_now["outcome"], "completed")
        self.assertEqual(receipt_now["result"]["text"], complete["text"])
        self.assertIsNotNone(receipt_now["usage"])

        transcript = await client.call("session.transcript", {"session_id": sid, "limit": 1})
        self.assertEqual(len(transcript["rows"]), 1)
        self.assertEqual(transcript["rows"][0]["role"], "user")
        self.assertIsNotNone(transcript["next_cursor"])
        page2 = await client.call(
            "session.transcript", {"session_id": sid, "limit": 1, "cursor": transcript["next_cursor"]}
        )
        self.assertEqual(page2["rows"][0]["role"], "assistant")
        self.assertEqual(page2["rows"][0]["text"], complete["text"])
        self.assertIsNone(page2["next_cursor"])
        latest = await client.call("session.transcript", {"session_id": sid, "order": "latest", "limit": 1})
        self.assertEqual(latest["rows"][0]["role"], "assistant")

        resumed = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(len(resumed["messages"]), 2)
        self.assertFalse(resumed["running"])
        self.assertEqual(resumed["last_sequence"], events[-1].seq)
        subscription_id = resumed["subscription_id"]

        # session.mutate rename: revision fence, idempotency, conflict.
        renamed = await client.call(
            "session.mutate",
            {
                "session_id": sid,
                "request_id": "mut-1",
                "expected_revision": 0,
                "operation": "rename",
                "payload": {"title": "新标题"},
            },
        )
        self.assertEqual(renamed["operation"], "rename")
        self.assertEqual(renamed["revision"], 1)
        self.assertEqual(renamed["title"], "新标题")
        await self.wait_until(
            lambda: any(e.type == "session.title" and e.session_id == sid for e in client.events),
            message="session.title event",
        )
        again = await client.call(
            "session.mutate",
            {
                "session_id": sid,
                "request_id": "mut-1",
                "expected_revision": 0,
                "operation": "rename",
                "payload": {"title": "ignored"},
            },
        )
        self.assertEqual(again["title"], "新标题")
        self.assertEqual(again["revision"], 1)
        with self.assertRaises(RpcError) as conflict:
            await client.call(
                "session.mutate",
                {
                    "session_id": sid,
                    "request_id": "mut-2",
                    "expected_revision": 0,
                    "operation": "rename",
                    "payload": {"title": "stale"},
                },
            )
        self.assertEqual(conflict.exception.code, 4001)
        self.assertEqual(conflict.exception.data["reason"], "revision_conflict")
        with self.assertRaises(RpcError) as missing:
            await client.call("session.mutate", {"session_id": sid, "operation": "rename", "payload": {}})
        self.assertEqual(missing.exception.data["reason"], "request_id_required")
        with self.assertRaises(RpcError) as missing_rev:
            await client.call(
                "session.mutate", {"session_id": sid, "request_id": "mut-3", "operation": "rename", "payload": {}}
            )
        self.assertEqual(missing_rev.exception.data["reason"], "expected_revision_required")

        detached = await client.call(
            "session.detach", {"session_id": sid, "subscription_id": subscription_id}
        )
        self.assertTrue(detached["detached"])
        detached_again = await client.call(
            "session.detach", {"session_id": sid, "subscription_id": subscription_id}
        )
        self.assertFalse(detached_again["detached"])
        # Detach dropped the viewer; the session itself is still resumable.
        resumed_again = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(resumed_again["session_id"], sid)
        self.assertEqual(len(resumed_again["messages"]), 2)

        # Unknown session / unknown operation / missing id errors.
        with self.assertRaises(RpcError) as not_found:
            await client.call("session.resume", {"session_id": "sess-missing"})
        self.assertEqual(not_found.exception.message, "not_found")
        with self.assertRaises(RpcError) as bad_op:
            await client.call(
                "session.mutate",
                {
                    "session_id": sid,
                    "request_id": "mut-4",
                    "expected_revision": 1,
                    "operation": "do-not-exist",
                    "payload": {},
                },
            )
        self.assertEqual(bad_op.exception.data["reason"], "unknown_operation")
        with self.assertRaises(RpcError) as missing_sid:
            await client.call("prompt.submit", {"text": "no session"})
        self.assertEqual(missing_sid.exception.data["reason"], "missing_session_id")

    async def test_session_list_archive_and_rest_visibility(self) -> None:
        client = await self.connect()
        await self.wait_ready(client)
        first = await self.create_session(client, title="Alpha")
        second = await self.create_session(client, title="Beta")
        await client.call(
            "session.mutate",
            {
                "session_id": first["session_id"],
                "request_id": "archive-1",
                "expected_revision": 0,
                "operation": "archive",
                "payload": {"archived": True},
            },
        )
        live = await client.call("session.list", {"scope": "live"})
        live_ids = [row["session_id"] for row in live["sessions"]]
        self.assertNotIn(first["session_id"], live_ids)
        self.assertIn(second["session_id"], live_ids)
        stored = await client.call("session.list", {"scope": "stored", "limit": 1})
        self.assertEqual(len(stored["sessions"]), 1)
        self.assertIsNotNone(stored["next_cursor"])
        stored2 = await client.call(
            "session.list", {"scope": "stored", "limit": 1, "cursor": stored["next_cursor"]}
        )
        self.assertEqual(len(stored2["sessions"]), 1)
        self.assertNotEqual(stored2["sessions"][0]["session_id"], stored["sessions"][0]["session_id"])
        search = await client.call("session.list", {"scope": "stored", "query": "beta"})
        self.assertEqual([row["session_id"] for row in search["sessions"]], [second["session_id"]])

        rest = await http_request(self.sim.port, "GET", "/api/sessions", token=TOKEN)
        self.assertEqual(rest.status, 200, rest.body)
        rest_ids = [row["session_id"] for row in rest.json()["sessions"]]
        self.assertIn(first["session_id"], rest_ids)
        detail = await http_request(
            self.sim.port, "GET", "/api/sessions/" + second["session_id"], token=TOKEN
        )
        self.assertEqual(detail.status, 200, detail.body)
        self.assertEqual(detail.json()["session"]["title"], "Beta")

        deleted = await client.call(
            "session.mutate",
            {
                "session_id": second["session_id"],
                "request_id": "del-1",
                "expected_revision": 0,
                "operation": "delete",
                "payload": {},
            },
        )
        self.assertTrue(deleted["deleted"])
        with self.assertRaises(RpcError) as gone:
            await client.call("session.resume", {"session_id": second["session_id"]})
        self.assertEqual(gone.exception.message, "not_found")
        missing_rest = await http_request(
            self.sim.port, "GET", "/api/sessions/" + second["session_id"], token=TOKEN
        )
        self.assertEqual(missing_rest.status, 404)


class ReplayTest(FixtureTestBase):
    async def test_events_since_window_and_epoch(self) -> None:
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "first"})
        events = await self.wait_complete(client, sid)
        seqs = [event.seq for event in events]
        latest = seqs[-1]
        epoch = events[-1].raw["replay_epoch"]

        window = await client.call(
            "session.events.since", {"session_id": sid, "last_sequence": seqs[0]}
        )
        self.assertFalse(window["snapshot_required"])
        self.assertFalse(window["truncated"])
        self.assertEqual([item["seq"] for item in window["events"]], seqs[1:])
        self.assertEqual(window["latest_seq"], latest)
        self.assertEqual(window["last_sequence"], latest)
        self.assertEqual(window["count"], len(seqs) - 1)
        self.assertEqual(window["epoch"], epoch)
        self.assertEqual(window["replay_epoch"], epoch)
        self.assertEqual(window["open_requests"], [])
        self.assertEqual(window["events"][0]["type"], "message.delta")
        self.assertEqual(window["events"][0]["session_id"], sid)

        empty = await client.call("session.events.since", {"session_id": sid, "last_sequence": latest})
        self.assertEqual(empty["events"], [])
        self.assertEqual(empty["count"], 0)
        self.assertFalse(empty["snapshot_required"])
        self.assertEqual(empty["latest_seq"], latest)

        # last_seen is accepted as the legacy alias of last_sequence.
        alias = await client.call("session.events.since", {"session_id": sid, "last_seen": latest - 1})
        self.assertEqual(alias["count"], 1)

        stale_epoch = await client.call(
            "session.events.since", {"session_id": sid, "last_sequence": 0, "replay_epoch": "old-epoch"}
        )
        self.assertTrue(stale_epoch["snapshot_required"])
        self.assertTrue(stale_epoch["truncated"])
        self.assertEqual(stale_epoch["events"], [])
        self.assertEqual(stale_epoch["epoch"], epoch)

        ahead = await client.call("session.events.since", {"session_id": sid, "last_sequence": latest + 5})
        self.assertTrue(ahead["snapshot_required"])
        self.assertEqual(ahead["events"], [])

        resumed = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(len(resumed["messages"]), 2)
        self.assertEqual(resumed["last_sequence"], latest)

    async def test_replay_gap_requires_snapshot(self) -> None:
        self.sim.set_scenario("replay_gap")
        self.assertEqual(self.sim.scenario.replay_limit, 4)
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "gap"})
        events = await self.wait_complete(client, sid)
        latest = events[-1].seq
        self.assertGreater(latest, 4)
        # Split the reply with the scenario's own chunk size; the turn has > replay_limit events.
        gap = await client.call("session.events.since", {"session_id": sid, "last_sequence": 0})
        self.assertTrue(gap["snapshot_required"])
        self.assertTrue(gap["truncated"])
        self.assertEqual(gap["events"], [])
        self.assertEqual(gap["latest_seq"], latest)
        # A cursor inside the retained window still replays cleanly.
        within = await client.call(
            "session.events.since", {"session_id": sid, "last_sequence": latest - 2}
        )
        self.assertFalse(within["snapshot_required"])
        self.assertEqual(within["count"], 2)
        resumed = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(len(resumed["messages"]), 2)


    async def test_reconnect_mid_stream_replays_tail(self) -> None:
        self.sim.set_scenario("reconnect_replay")
        expected_text = self.sim.scenario.reply_text
        first = await self.connect()
        await self.wait_ready(first)
        snapshot = await self.create_session(first)
        sid = snapshot["session_id"]
        await first.call("prompt.submit", {"session_id": sid, "text": "disconnect mid stream"})
        await self.wait_until(
            lambda: len(self.events_for(first, sid, "message.delta")) >= 1,
            message="first delta before disconnect",
        )
        seen = self.events_for(first, sid)
        last_seen = max(event.seq for event in seen)
        seen_deltas = "".join(event.payload["text"] for event in seen if event.type == "message.delta")
        await first.close()
        # The turn keeps running with no viewers; give it time to emit into the replay ring.
        await asyncio.sleep(0.15)
        second = await self.connect()
        await self.wait_ready(second)
        replay = await second.call(
            "session.events.since", {"session_id": sid, "last_sequence": last_seen}
        )
        self.assertFalse(replay["snapshot_required"])
        self.assertFalse(replay["truncated"])
        self.assertGreater(replay["count"], 0)
        self.assertEqual(replay["events"][0]["seq"], last_seen + 1)
        replayed = replay["events"]
        # Wait for completion if the turn had not finished when the replay was taken.
        if not any(item["type"] == "message.complete" for item in replayed):
            await second.call("session.resume", {"session_id": sid})
            await self.wait_complete(second, sid)
            replay = await second.call(
                "session.events.since", {"session_id": sid, "last_sequence": last_seen}
            )
            replayed = replay["events"]
        tail_deltas = "".join(
            item["payload"]["text"] for item in replayed if item["type"] == "message.delta"
        )
        complete = next(item for item in replayed if item["type"] == "message.complete")
        self.assertEqual(complete["payload"]["status"], "complete")
        self.assertEqual(seen_deltas + tail_deltas, expected_text)
        self.assertEqual(complete["payload"]["text"], expected_text)
        self.assertTrue(all(item["session_id"] == sid for item in replayed))
        self.assertEqual(
            [item["seq"] for item in replayed], list(range(last_seen + 1, last_seen + 1 + len(replayed)))
        )
        resumed = await second.call("session.resume", {"session_id": sid})
        self.assertFalse(resumed["running"])
        self.assertEqual(len(resumed["messages"]), 2)
        self.assertEqual(resumed["messages"][1]["text"], expected_text)


class TurnControlTest(FixtureTestBase):
    async def test_slow_stream_interrupt(self) -> None:
        self.sim.set_scenario("slow_stream")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        receipt = await client.call("prompt.submit", {"session_id": sid, "text": "stop me"})
        generation = receipt["execution_generation"]
        self.assertEqual(generation, 1)

        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.delta")) >= 1,
            message="first message.delta",
        )
        started = time.monotonic()
        in_progress = await client.call("prompt.receipt", {"session_id": sid, "admission_id": receipt["admission_id"]})
        self.assertEqual(in_progress["status"], "started")
        snapshot_running = await client.call("session.resume", {"session_id": sid})
        self.assertTrue(snapshot_running["running"])

        # Wrong generation is refused while the turn is live.
        with self.assertRaises(RpcError) as bad_gen:
            await client.call(
                "session.interrupt", {"session_id": sid, "execution_generation": 99}
            )
        self.assertEqual(bad_gen.exception.data["reason"], "execution_generation_mismatch")

        handle = await client.call(
            "session.interrupt", {"session_id": sid, "execution_generation": generation}
        )
        self.assertEqual(handle["execution_state"], "running")
        self.assertEqual(handle["execution_generation"], generation)

        events = await self.wait_complete(client, sid)
        complete = events[-1]
        self.assertEqual(complete.payload["status"], "interrupted")
        self.assertTrue(complete.payload["partial"])
        streamed = "".join(event.payload["text"] for event in events if event.type == "message.delta")
        self.assertEqual(complete.payload["text"], streamed)
        self.assertTrue(complete.payload["text"])
        self.assertTrue("慢速流式输出".startswith(streamed) or streamed.startswith("慢速"))
        self.assertLess(time.monotonic() - started, 5)
        await asyncio.sleep(0.15)
        latest = [event for event in self.events_for(client, sid) if event.seq is not None][-1]
        self.assertEqual(latest.type, "message.complete")

        final = await client.call(
            "prompt.receipt", {"session_id": sid, "admission_id": receipt["admission_id"], "include_result": True}
        )
        self.assertEqual(final["status"], "terminal")
        self.assertEqual(final["outcome"], "interrupted")

        # Interrupt on an idle session is a no-op handle.
        idle = await client.call("session.interrupt", {"session_id": sid, "execution_generation": generation})
        self.assertEqual(idle["execution_state"], "idle")

    async def test_queued_admission_cancel_and_hold_queue(self) -> None:
        self.sim.set_scenario("slow_stream")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        first = await client.call("prompt.submit", {"session_id": sid, "text": "first"})
        second = await client.call("prompt.submit", {"session_id": sid, "text": "second"})
        self.assertEqual(second["status"], "queued")
        self.assertIsNone(second["execution_generation"])

        snapshot_mid = await client.call("session.resume", {"session_id": sid})
        self.assertEqual([entry["text"] for entry in snapshot_mid["pending"]], ["second"])
        self.assertEqual(snapshot_mid["pending"][0]["controls"], ["steer", "replace"])

        cancelled = await client.call(
            "prompt.cancel", {"session_id": sid, "admission_id": second["admission_id"]}
        )
        self.assertEqual(cancelled["status"], "terminal")
        self.assertEqual(cancelled["outcome"], "cancelled")
        await self.wait_complete(client, sid)
        await asyncio.sleep(0.1)
        starts = self.events_for(client, sid, "message.start")
        self.assertEqual(len(starts), 1)
        self.assertEqual(starts[0].payload["user_text"], "first")

        # Cancel a running turn through prompt.cancel; the receipt is terminal.
        third = await client.call("prompt.submit", {"session_id": sid, "text": "third"})
        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.start")) >= 2, message="second turn start"
        )
        live_cancel = await client.call(
            "prompt.cancel", {"session_id": sid, "admission_id": third["admission_id"]}
        )
        self.assertEqual(live_cancel["status"], "terminal")
        self.assertEqual(live_cancel["outcome"], "interrupted")
        await self.wait_complete(client, sid, min_count=2)

        # hold_queue pauses queued rows until prompt.resume_queue.
        fourth = await client.call("prompt.submit", {"session_id": sid, "text": "fourth"})
        fifth = await client.call("prompt.submit", {"session_id": sid, "text": "fifth"})
        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.start")) >= 3, message="third turn start"
        )
        hold = await client.call(
            "session.interrupt",
            {
                "session_id": sid,
                "execution_generation": fourth["execution_generation"],
                "hold_queue": True,
            },
        )
        self.assertTrue(hold["hold_stored"])
        await self.wait_complete(client, sid, min_count=3)
        held = await client.call("session.resume", {"session_id": sid})
        self.assertTrue(held["queue_held"])
        self.assertEqual([entry["text"] for entry in held["pending"]], ["fifth"])
        await asyncio.sleep(0.15)
        self.assertEqual(len(self.events_for(client, sid, "message.start")), 3)

        resumed = await client.call("prompt.resume_queue", {"session_id": sid})
        self.assertEqual(resumed["ref"]["session_id"], sid)
        await self.wait_complete(client, sid, min_count=4)
        starts = self.events_for(client, sid, "message.start")
        self.assertEqual(len(starts), 4)
        self.assertEqual(starts[-1].payload["user_text"], "fifth")
        del first, fifth

    async def test_steer_redirect_and_queued_edit(self) -> None:
        self.sim.set_scenario("slow_stream")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]

        idle_steer = await client.call("session.steer", {"session_id": sid, "text": "idle"})
        self.assertEqual(idle_steer["status"], "rejected")
        self.assertFalse(idle_steer["delivered"])

        first = await client.call("prompt.submit", {"session_id": sid, "text": "turn one"})
        generation = first["execution_generation"]
        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.start")) >= 1, message="turn one start"
        )
        steered = await client.call(
            "session.steer", {"session_id": sid, "execution_generation": generation, "text": "引导文本"}
        )
        self.assertEqual(steered["status"], "queued")
        self.assertEqual(steered["text"], "引导文本")
        self.assertIsInstance(steered["submission_id"], str)

        with self.assertRaises(RpcError) as bad_gen:
            await client.call(
                "session.steer",
                {"session_id": sid, "execution_generation": generation + 5, "text": "wrong gen"},
            )
        self.assertEqual(bad_gen.exception.data["reason"], "execution_generation_mismatch")

        redirected = await client.call(
            "session.redirect",
            {"session_id": sid, "execution_generation": generation, "text": "turn two"},
        )
        self.assertEqual(redirected["status"], "redirected")
        self.assertIsInstance(redirected["submission_id"], str)

        # While the redirected turn is streaming, queue an admission, replace it and steer it away.
        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.start")) >= 2,
            message="redirect turn start",
        )
        queued = await client.call("prompt.submit", {"session_id": sid, "text": "queued text"})
        self.assertEqual(queued["status"], "queued")
        replaced = await client.call(
            "prompt.replace_queued",
            {
                "session_id": sid,
                "admission_id": queued["admission_id"],
                "submission_id": "sub-replaced",
                "text": "替换后的文本",
            },
        )
        self.assertEqual(replaced["status"], "queued")
        self.assertNotEqual(replaced["admission_id"], queued["admission_id"])
        steered_queued = await client.call(
            "prompt.steer_queued", {"session_id": sid, "admission_id": replaced["admission_id"]}
        )
        self.assertEqual(steered_queued["outcome"], "steered")
        with self.assertRaises(RpcError) as already_started:
            await client.call(
                "prompt.steer_queued", {"session_id": sid, "admission_id": replaced["admission_id"]}
            )
        self.assertEqual(already_started.exception.message, "admission_started")

        await self.wait_complete(client, sid, min_count=1)
        await self.wait_complete(client, sid, min_count=2)
        await asyncio.sleep(0.1)
        starts = self.events_for(client, sid, "message.start")
        self.assertEqual(len(starts), 2)
        self.assertEqual(starts[1].payload["user_text"], "turn two")
        await asyncio.sleep(0.15)
        texts = [event.payload["user_text"] for event in self.events_for(client, sid, "message.start")]
        self.assertEqual(texts, ["turn one", "turn two"])
        self.assertNotIn("替换后的文本", texts)
        self.assertNotIn("queued text", texts)

    async def test_tool_failure_and_long_output(self) -> None:
        self.sim.set_scenario("tool_failure")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "run tool"})
        events = await self.wait_complete(client, sid)
        types = [event.type for event in events]
        self.assertEqual(types[0], "message.start")
        self.assertEqual(types[1], "tool.start")
        self.assertEqual(types[2], "tool.complete")
        tool_start = events[1].payload
        tool_complete = events[2].payload
        self.assertEqual(tool_start["tool_id"], tool_complete["tool_id"])
        self.assertEqual(tool_start["name"], "terminal")
        self.assertEqual(tool_start["args"], {"command": "rm -rf build"})
        self.assertFalse(tool_complete["result"]["ok"])
        self.assertEqual(tool_complete["result"]["error"], "fixture tool failed")
        self.assertEqual(tool_complete["summary"], "failed")
        self.assertEqual(events[-1].payload["status"], "complete")
        self.assertEqual(events[-1].payload["text"], "工具执行失败，已回退到安全路径。")

        self.sim.set_scenario("long_output")
        snapshot2 = await self.create_session(client)
        sid2 = snapshot2["session_id"]
        await client.call("prompt.submit", {"session_id": sid2, "text": "long"})
        long_events = await self.wait_complete(client, sid2)
        deltas = [event for event in long_events if event.type == "message.delta"]
        complete = long_events[-1].payload
        self.assertEqual(len(complete["text"]), len("Hermes fixture long output: ") + 200 * 10)
        self.assertEqual(len(deltas), 26)
        self.assertEqual("".join(event.payload["text"] for event in deltas), complete["text"])
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(long_events[-1].seq, long_events[-1].seq)  # sanity: seq present
        seq_list = [event.seq for event in long_events]
        self.assertEqual(seq_list, list(range(seq_list[0], seq_list[0] + len(seq_list))))


class ConcurrencyTest(FixtureTestBase):
    async def test_concurrent_sessions_same_and_separate_connections(self) -> None:
        self.sim.set_scenario("concurrent_sessions")
        conn_a = await self.connect()
        conn_b = await self.connect()
        await self.wait_ready(conn_a)
        await self.wait_ready(conn_b)

        s1 = await self.create_session(conn_a, title="A1")
        s2 = await self.create_session(conn_a, title="A2")
        s3 = await self.create_session(conn_b, title="B1")
        await conn_a.call("prompt.submit", {"session_id": s1["session_id"], "text": "s1"})
        await conn_a.call("prompt.submit", {"session_id": s2["session_id"], "text": "s2"})
        await conn_b.call("prompt.submit", {"session_id": s3["session_id"], "text": "s3"})

        await self.wait_complete(conn_a, s1["session_id"])
        await self.wait_complete(conn_a, s2["session_id"])
        await self.wait_complete(conn_b, s3["session_id"])

        for sid in (s1["session_id"], s2["session_id"]):
            events = self.events_for(conn_a, sid)
            deltas = [event.payload["text"] for event in events if event.type == "message.delta"]
            complete = [event for event in events if event.type == "message.complete"][0]
            self.assertEqual("".join(deltas), CONCURRENT_TEXT)
            self.assertEqual(complete.payload["text"], CONCURRENT_TEXT)
            seqs = [event.seq for event in events]
            self.assertEqual(seqs, list(range(1, len(seqs) + 1)))
        # Same connection: both sessions' turns interleave, each event is tagged with its own sid
        # and carries only that session's text.
        starts = [e for e in conn_a.events if e.type == "message.start" and e.session_id in (s1["session_id"], s2["session_id"])]
        self.assertEqual(len(starts), 2)
        for event in conn_a.events:
            if event.type == "message.delta" and event.session_id in (s1["session_id"], s2["session_id"]):
                self.assertIn(event.payload["text"], CONCURRENT_TEXT)

        # Separate connections: no cross-session frames leak.
        self.assertEqual(self.events_for(conn_a, s3["session_id"]), [])
        self.assertEqual(self.events_for(conn_b, s1["session_id"]), [])
        events_b = self.events_for(conn_b, s3["session_id"])
        deltas_b = [event.payload["text"] for event in events_b if event.type == "message.delta"]
        self.assertEqual("".join(deltas_b), CONCURRENT_TEXT)


class ApprovalAndClarifyTest(FixtureTestBase):
    async def test_approval_hold_answer_with_response_frame(self) -> None:
        self.sim.set_scenario("approval_hold")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        receipt = await client.call("prompt.submit", {"session_id": sid, "text": "run command"})
        request = await self.wait_request(client, "approval")
        self.assertEqual(request["method"], "approval")
        self.assertTrue(request["id"].startswith("srq-"))
        params = request["params"]
        self.assertEqual(params["session_id"], sid)
        self.assertEqual(params["choices"], ["once", "session", "always", "deny"])
        self.assertEqual(params["kind"], "command")
        self.assertEqual(params["command"], "rm -rf build")
        self.assertEqual(params["execution_generation"], receipt["execution_generation"])
        self.assertEqual(params["request_id"], params["prompt_id"])
        self.assertTrue(params["prompt_id"].startswith("req-"))

        pending = await client.call("approval.pending", {"session_id": sid})
        self.assertEqual(len(pending["approvals"]), 1)
        self.assertEqual(pending["approvals"][0]["request_id"], params["request_id"])
        ack = await client.call(
            "approval.received", {"session_id": sid, "request_id": params["request_id"]}
        )
        self.assertTrue(ack["acknowledged"])

        mid = await client.call("session.resume", {"session_id": sid})
        self.assertTrue(mid["running"])
        self.assertEqual(len(mid["prompts"]), 1)
        self.assertEqual(mid["prompts"][0]["kind"], "approval")
        self.assertEqual(mid["prompts"][0]["prompt_id"], params["prompt_id"])
        self.assertEqual(mid["prompts"][0]["choices"], ["once", "session", "always", "deny"])
        self.assertEqual([entry["id"] for entry in mid["open_requests"]], [request["id"]])

        # Answer via a JSON-RPC response sharing the server request id.
        await client.answer_request(request["id"], {"choice": "once"})
        events = await self.wait_complete(client, sid)
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertTrue(tool_complete.payload["result"]["ok"])
        self.assertEqual(tool_complete.payload["result"]["choice"], "once")
        self.assertEqual(tool_complete.payload["summary"], "approved")
        complete = events[-1].payload
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(complete["text"], "审批已通过，命令执行完成。")

        after = await client.call("approval.pending", {"session_id": sid})
        self.assertEqual(after["approvals"], [])
        resolved = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(resolved["open_requests"], [])
        self.assertEqual(resolved["prompts"], [])
        already = await client.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": params["execution_generation"],
                "prompt_id": params["prompt_id"],
                "choice": "deny",
            },
        )
        self.assertEqual(already["status"], "already_resolved")

    async def test_approval_respond_rpc_deny_and_generation_fence(self) -> None:
        self.sim.set_scenario("approval_hold")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "danger"})
        request = await self.wait_request(client, "approval")
        params = request["params"]

        with self.assertRaises(RpcError) as bad_gen:
            await client.call(
                "approval.respond",
                {
                    "session_id": sid,
                    "execution_generation": 999,
                    "prompt_id": params["prompt_id"],
                    "choice": "once",
                },
            )
        self.assertEqual(bad_gen.exception.code, 4001)
        self.assertEqual(bad_gen.exception.data["reason"], "execution_generation_mismatch")
        with self.assertRaises(RpcError) as bad_choice:
            await client.call(
                "approval.respond",
                {
                    "session_id": sid,
                    "execution_generation": params["execution_generation"],
                    "prompt_id": params["prompt_id"],
                    "choice": "maybe",
                },
            )
        self.assertEqual(bad_choice.exception.data["reason"], "invalid_choice")

        resolved = await client.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": params["execution_generation"],
                "prompt_id": params["prompt_id"],
                "choice": "deny",
            },
        )
        self.assertEqual(resolved, {"status": "resolved", "prompt_id": params["prompt_id"]})
        events = await self.wait_complete(client, sid)
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertFalse(tool_complete.payload["result"]["ok"])
        self.assertTrue(tool_complete.payload["result"]["denied"])
        self.assertEqual(tool_complete.payload["summary"], "denied")
        self.assertEqual(events[-1].payload["status"], "complete")
        self.assertEqual(events[-1].payload["text"], "审批被拒绝，未执行命令。")

    async def test_approval_timeout_and_cancel_events(self) -> None:
        for scenario, expected_reason, expected_error in (
            ("approval_timeout", "timeout", "approval_timeout"),
            ("approval_cancel", "cancelled", "approval_cancelled"),
        ):
            self.sim.set_scenario(scenario)
            client = await self.connect()
            await self.wait_ready(client)
            snapshot = await self.create_session(client)
            sid = snapshot["session_id"]
            await client.call("prompt.submit", {"session_id": sid, "text": "wait"})
            events = await self.wait_complete(client, sid)
            types = [event.type for event in events]
            self.assertIn("request.cancel", types)
            self.assertIn("approval.cancelled", types)
            request_cancel = next(event for event in events if event.type == "request.cancel")
            cancelled = next(event for event in events if event.type == "approval.cancelled")
            self.assertEqual(request_cancel.payload["method"], "approval")
            self.assertEqual(request_cancel.payload["reason"], expected_reason)
            self.assertTrue(request_cancel.payload["id"].startswith("srq-"))
            self.assertEqual(cancelled.payload["reason"], expected_reason)
            self.assertEqual(cancelled.payload["cancelled_count"], 1)
            self.assertEqual(cancelled.payload["session_id"], sid)
            self.assertEqual(cancelled.payload["stored_session_id"], sid)
            request_entry = request_cancel.payload["id"]
            self.assertEqual(len(cancelled.payload["request_ids"]), 1)
            complete = events[-1].payload
            self.assertEqual(complete["status"], "interrupted")
            self.assertTrue(complete["partial"])
            self.assertEqual(complete["error"], expected_error)
            self.assertEqual(complete["text"], "")
            # Ordering: request.cancel -> approval.cancelled -> message.complete.
            self.assertLess(request_cancel.seq, cancelled.seq)
            self.assertLess(cancelled.seq, events[-1].seq)
            self.assertIsNotNone(request_entry)
            resumed = await client.call("session.resume", {"session_id": sid})
            self.assertEqual(resumed["open_requests"], [])
            self.assertFalse(resumed["running"])
            await client.close()

    async def test_approval_survives_reconnect_and_interrupt_cancels(self) -> None:
        self.sim.set_scenario("approval_hold")
        first = await self.connect()
        await self.wait_ready(first)
        snapshot = await self.create_session(first)
        sid = snapshot["session_id"]
        await first.call("prompt.submit", {"session_id": sid, "text": "long running"})
        request = await self.wait_request(first, "approval")
        params = request["params"]
        await first.close()
        await asyncio.sleep(0.1)

        state = await self.control_state()
        entry = next(item for item in state["sessions"] if item["session_id"] == sid)
        self.assertTrue(entry["running"])
        self.assertEqual(entry["open_requests"][0]["id"], request["id"])

        second = await self.connect()
        await self.wait_ready(second)
        resumed = await second.call("session.resume", {"session_id": sid})
        self.assertTrue(resumed["running"])
        self.assertEqual(len(resumed["open_requests"]), 1)
        self.assertEqual(resumed["open_requests"][0]["id"], request["id"])
        self.assertEqual(resumed["open_requests"][0]["method"], "approval")
        self.assertEqual(resumed["prompts"][0]["prompt_id"], params["prompt_id"])
        replay = await second.call("session.events.since", {"session_id": sid, "last_sequence": 0})
        self.assertEqual(len(replay["open_requests"]), 1)
        self.assertEqual(replay["open_requests"][0]["id"], request["id"])

        answered = await second.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": params["execution_generation"],
                "prompt_id": params["prompt_id"],
                "choice": "session",
            },
        )
        self.assertEqual(answered["status"], "resolved")
        events = await self.wait_complete(second, sid)
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertEqual(tool_complete.payload["result"]["choice"], "session")
        self.assertEqual(events[-1].payload["status"], "complete")
        await second.close()

        # Interrupting a turn waiting for approval withdraws the card with reason=interrupt.
        third = await self.connect()
        await self.wait_ready(third)
        snapshot2 = await self.create_session(third)
        sid2 = snapshot2["session_id"]
        receipt = await third.call("prompt.submit", {"session_id": sid2, "text": "interrupt me"})
        await self.wait_request(third, "approval")
        handle = await third.call(
            "session.interrupt",
            {"session_id": sid2, "execution_generation": receipt["execution_generation"]},
        )
        self.assertEqual(handle["execution_state"], "waiting")
        events2 = await self.wait_complete(third, sid2)
        cancel_event = next(event for event in events2 if event.type == "request.cancel")
        self.assertEqual(cancel_event.payload["reason"], "interrupt")
        cancelled = next(event for event in events2 if event.type == "approval.cancelled")
        self.assertEqual(cancelled.payload["reason"], "interrupt")
        tool_complete2 = next(event for event in events2 if event.type == "tool.complete")
        self.assertTrue(tool_complete2.payload["result"]["cancelled"])
        complete2 = events2[-1].payload
        self.assertEqual(complete2["status"], "interrupted")
        self.assertTrue(complete2["partial"])
        self.assertIsNone(complete2["error"])
        self.assertEqual(complete2["text"], "")
        resumed2 = await third.call("session.resume", {"session_id": sid2})
        self.assertEqual(resumed2["open_requests"], [])
        self.assertFalse(resumed2["running"])

    async def test_clarify_lock_and_respond(self) -> None:
        self.sim.set_scenario("clarify_hold")
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "ask me"})
        request = await self.wait_request(client, "clarify")
        params = request["params"]
        self.assertEqual(params["session_id"], sid)
        self.assertEqual(params["questions"][0]["qid"], "q1")
        self.assertEqual(params["questions"][0]["choices"], ["staging", "production"])

        lock = await client.call(
            "clarify.lock",
            {"request_id": request["id"], "question_id": "q1", "answer": "staging"},
        )
        self.assertEqual(lock["status"], "ok")
        self.assertEqual(lock["remaining"], [])
        events = await self.wait_complete(client, sid)
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertEqual(tool_complete.payload["name"], "clarify")
        self.assertEqual(tool_complete.payload["result"]["answers"], {"q1": "staging"})
        self.assertEqual(events[-1].payload["status"], "complete")
        self.assertEqual(events[-1].payload["text"], "已收到你的回答。")

        expired = await client.call(
            "clarify.lock",
            {"request_id": request["id"], "question_id": "q1", "answer": "production"},
        )
        self.assertEqual(expired["status"], "expired")

        # Single-answer canonical clarify.respond (maps to the first question).
        await client.call("prompt.submit", {"session_id": sid, "text": "ask again"})
        second_request = await self.wait_request(client, "clarify", index=1)
        second_params = second_request["params"]
        with self.assertRaises(RpcError) as bad_gen:
            await client.call(
                "clarify.respond",
                {
                    "session_id": sid,
                    "execution_generation": 99,
                    "prompt_id": second_params["prompt_id"],
                    "answer": "production",
                },
            )
        self.assertEqual(bad_gen.exception.data["reason"], "execution_generation_mismatch")
        answered = await client.call(
            "clarify.respond",
            {
                "session_id": sid,
                "execution_generation": second_params["execution_generation"],
                "prompt_id": second_params["prompt_id"],
                "answer": "production",
            },
        )
        self.assertEqual(answered, {"status": "resolved", "prompt_id": second_params["prompt_id"]})
        await self.wait_complete(client, sid, min_count=2)
        completes = self.events_for(client, sid, "tool.complete")
        self.assertEqual(completes[-1].payload["result"]["answers"], {"q1": "production"})
        again = await client.call(
            "clarify.respond",
            {
                "session_id": sid,
                "execution_generation": second_params["execution_generation"],
                "prompt_id": second_params["prompt_id"],
                "answer": "production",
            },
        )
        self.assertEqual(again["status"], "already_resolved")

    async def test_clarify_timeout_cancel(self) -> None:
        for scenario, expected_reason, expected_error in (
            ("clarify_timeout", "timeout", "clarify_timeout"),
            ("clarify_cancel", "cancelled", "clarify_cancelled"),
        ):
            self.sim.set_scenario(scenario)
            client = await self.connect()
            await self.wait_ready(client)
            snapshot = await self.create_session(client)
            sid = snapshot["session_id"]
            await client.call("prompt.submit", {"session_id": sid, "text": "timeout"})
            events = await self.wait_complete(client, sid)
            cancel_event = next(event for event in events if event.type == "request.cancel")
            self.assertEqual(cancel_event.payload["method"], "clarify")
            self.assertEqual(cancel_event.payload["reason"], expected_reason)
            self.assertEqual([event for event in events if event.type == "approval.cancelled"], [])
            complete = events[-1].payload
            self.assertEqual(complete["status"], "interrupted")
            self.assertEqual(complete["error"], expected_error)
            self.assertTrue(complete["partial"])
            resumed = await client.call("session.resume", {"session_id": sid})
            self.assertEqual(resumed["open_requests"], [])
            await client.close()


class ServerDisconnectTest(FixtureTestBase):
    async def test_server_disconnect_1011_and_epoch_rotation(self) -> None:
        self.sim.set_scenario("server_disconnect")
        first = await self.connect()
        ready = await self.wait_ready(first)
        old_epoch = ready.payload["replay_epoch"]
        snapshot = await self.create_session(first)
        sid = snapshot["session_id"]
        old_session_epoch = snapshot["replay_epoch"]
        receipt = await first.call("prompt.submit", {"session_id": sid, "text": "before restart"})
        self.assertEqual(receipt["execution_generation"], 1)
        code = await first.wait_closed(timeout=10)
        self.assertEqual(code, 1011)
        await first.close()

        state = await self.control_state()
        self.assertEqual(state["authority_epoch"], 2)
        session_state = next(item for item in state["sessions"] if item["session_id"] == sid)
        self.assertFalse(session_state["running"])
        self.assertEqual(session_state["last_sequence"], 0)
        self.assertEqual(state["replay_epoch"] != old_epoch, True)

        second = await self.connect()
        ready2 = await self.wait_ready(second)
        self.assertNotEqual(ready2.payload["replay_epoch"], old_epoch)
        resumed = await second.call("session.resume", {"session_id": sid})
        self.assertEqual(resumed["session_id"], sid)
        self.assertFalse(resumed["running"])
        self.assertEqual(resumed["last_sequence"], 0)
        self.assertNotEqual(resumed["replay_epoch"], old_session_epoch)
        self.assertEqual(resumed["authority_epoch"], 2)
        self.assertEqual(len(resumed["messages"]), 1)
        self.assertEqual(resumed["messages"][0]["role"], "user")
        self.assertEqual(resumed["messages"][0]["text"], "before restart")
        self.assertEqual(resumed["open_requests"], [])

        # Any old cursor is now a gap: resume is the recovery path.
        stale = await second.call(
            "session.events.since",
            {"session_id": sid, "last_sequence": 2, "replay_epoch": old_session_epoch},
        )
        self.assertTrue(stale["snapshot_required"])
        self.assertTrue(stale["truncated"])
        self.assertEqual(stale["events"], [])
        # Even without an explicit epoch, a cursor beyond the reset sequence is a gap.
        ahead = await second.call("session.events.since", {"session_id": sid, "last_sequence": 2})
        self.assertTrue(ahead["snapshot_required"])

        # The session remains usable on the new epoch.
        await second.call("prompt.submit", {"session_id": sid, "text": "after restart"})
        events = await self.wait_complete(second, sid)
        self.assertEqual(events[-1].payload["status"], "complete")
        self.assertEqual(events[-1].payload["text"], "这段输出不会送达：服务端在发送中途断开。")
        self.assertEqual([event.seq for event in events], list(range(1, len(events) + 1)))

    async def test_forced_disconnect_and_reset_control(self) -> None:
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]

        response = await http_request(
            self.sim.port,
            "POST",
            "/__fixture/disconnect",
            body={"code": 1011, "reason": "fixture test disconnect"},
        )
        self.assertEqual(response.status, 200, response.body)
        self.assertEqual(response.json()["closed"], 1)
        self.assertTrue(response.json()["epoch_bumped"])
        self.assertEqual(await client.wait_closed(timeout=5), 1011)
        await client.close()

        reconnect = await self.connect()
        await self.wait_ready(reconnect)
        resumed = await reconnect.call("session.resume", {"session_id": sid})
        self.assertEqual(resumed["authority_epoch"], 2)
        state = await self.control_state()
        self.assertEqual(state["sessions"][0]["session_id"], sid)

        reset = await http_request(
            self.sim.port, "POST", "/__fixture/reset", body={"scenario": "normal"}
        )
        self.assertEqual(reset.status, 200, reset.body)
        self.assertEqual(reset.json()["scenario"], "normal")
        state_after = await self.control_state()
        self.assertEqual(state_after["sessions"], [])
        self.assertEqual(await reconnect.wait_closed(timeout=5), 1001)
        await reconnect.close()


if __name__ == "__main__":
    unittest.main()
