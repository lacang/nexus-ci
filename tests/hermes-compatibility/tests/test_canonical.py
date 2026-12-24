"""Canonical-wire (session_authority) tests aligned with the Hermes 1.1.0 recording.

Covers:
* gateway.ready session_authority / resumed_handshake (recorded keys);
* approval.request / clarify.request events + approval.respond / clarify.respond RPC +
  approval.settled / clarify.settled events (no server->client request frames);
* multi-viewer settled, timeout/cancel, reconnect replay (open_requests stays empty);
* message.complete status+outcome/content/persisted_turn, message.start minimal payload,
  message.delta segment boundary (text=null) and (turn_id, segment, offset) dedupe keys;
* session.resume running snapshot: pending started admission, no inflight/queued/pending_approval;
* session.mutate session.updated + session.info.payload.title (no session.title event);
* events.since requiring the per-session replay_epoch.
"""

from __future__ import annotations

import asyncio
import unittest

from fixture_base import FixtureTestBase

from hermes_gateway_fixture import RpcError


class CanonicalWireTest(FixtureTestBase):
    async def wait_event_type(self, client, sid: str, event_type: str, *, count: int = 1, timeout: float = 10.0):
        await self.wait_until(
            lambda: len(self.events_for(client, sid, event_type)) >= count,
            timeout=timeout,
            message="%s #%d for %s" % (event_type, count, sid),
        )
        return self.events_for(client, sid, event_type)[count - 1]

    async def test_ready_and_real_message_shapes(self) -> None:
        self.sim.set_scenario("canonical_normal")
        client = await self.connect()
        ready = await self.wait_ready(client)
        payload = ready.payload
        self.assertEqual(
            set(payload),
            {
                "skin",
                "skin_etag",
                "change_events",
                "heartbeat",
                "replay_epoch",
                "skin_profile",
                "profile_skins",
                "resumed_handshake",
                "session_authority",
                "reply_surface",
            },
        )
        self.assertTrue(payload["session_authority"])
        self.assertTrue(payload["resumed_handshake"])
        self.assertTrue(payload["reply_surface"])
        self.assertEqual(payload["skin"]["name"], "default")
        self.assertIsNone(client.selected_subprotocol)  # token query transport

        session = await self.create_session(
            client,
            title="canonical",
            client={"name": "nexus-ios", "version": "0.1", "kind": "mobile"},
        )
        sid = session["session_id"]
        receipt = await client.call(
            "prompt.submit", {"session_id": sid, "text": "你好", "submission_id": "sub-c1"}
        )
        self.assertEqual(
            set(receipt),
            {
                "admission_id",
                "ref",
                "sequence",
                "status",
                "outcome",
                "authority_epoch",
                "execution_generation",
            },
        )
        self.assertEqual(receipt["status"], "queued")
        self.assertIsNone(receipt["execution_generation"])
        self.assertIsNone(receipt["outcome"])

        events = await self.wait_complete(client, sid)
        start = events[0]
        self.assertEqual(start.type, "message.start")
        self.assertEqual(start.payload, {"turn_id": start.payload["turn_id"]})
        turn_id = start.payload["turn_id"]
        for event in events:
            envelope = set(event.raw)
            for key in (
                "type",
                "session_id",
                "payload",
                "seq",
                "replay_epoch",
                "authority_epoch",
                "execution_generation",
                "admission_id",
            ):
                self.assertIn(key, envelope, (event.type, key))
            self.assertEqual(event.raw["admission_id"], receipt["admission_id"])
            self.assertEqual(event.raw["execution_generation"], 1)
        deltas = [event for event in events if event.type == "message.delta"]
        for delta in deltas:
            self.assertEqual(delta.payload["turn_id"], turn_id)
            self.assertEqual(delta.payload["segment"], 0)
            self.assertIsInstance(delta.payload["offset"], int)
        complete = events[-1].payload
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(complete["outcome"], "completed")
        self.assertEqual(complete["content"], complete["text"])
        self.assertEqual(complete["admission_id"], receipt["admission_id"])
        self.assertNotIn("partial", complete)
        self.assertNotIn("error", complete)
        self.assertEqual(
            set(complete["persisted_turn"]),
            {"row_ids", "complete", "user_row_id", "user_row_ids", "final_assistant_row_id", "submission_id"},
        )
        self.assertEqual(complete["persisted_turn"]["submission_id"], "sub-c1")

        resumed = await client.call("session.resume", {"session_id": sid})
        # Real 1.1.0 snapshot: no inflight / queued / pending_approval keys.
        for key in ("inflight", "queued", "pending_approval"):
            self.assertNotIn(key, resumed)
        for key in (
            "session_id",
            "stored_session_id",
            "messages",
            "message_count",
            "todo_state",
            "running",
            "authority_epoch",
            "replay_epoch",
            "last_sequence",
            "subscription_id",
            "revision",
            "execution_generation",
            "pending",
            "queue_held",
            "prompts",
            "info",
            "pending_connection",
            "open_requests",
        ):
            self.assertIn(key, resumed)
        self.assertEqual(resumed["messages"][0]["role"], "user")
        self.assertEqual(resumed["messages"][0]["content"], "你好")
        self.assertEqual(resumed["messages"][1]["role"], "assistant")
        self.assertEqual(resumed["messages"][1]["content"], complete["text"])
        self.assertEqual(resumed["messages"][1]["finish_reason"], "stop")

    async def test_events_since_requires_session_epoch(self) -> None:
        self.sim.set_scenario("canonical_normal")
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client)
        sid = session["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "epoch"})
        events = await self.wait_complete(client, sid)
        latest = events[-1].seq
        epoch = events[-1].raw["replay_epoch"]
        missing = await client.call("session.events.since", {"session_id": sid, "last_sequence": 0})
        self.assertTrue(missing["snapshot_required"])
        self.assertTrue(missing["truncated"])
        self.assertEqual(missing["events"], [])
        self.assertEqual(missing["latest_seq"], latest)
        ok = await client.call(
            "session.events.since",
            {"session_id": sid, "last_sequence": latest - 1, "replay_epoch": epoch},
        )
        self.assertFalse(ok["snapshot_required"])
        self.assertEqual(ok["count"], 1)
        self.assertEqual(ok["events"][0]["seq"], latest)

    async def test_mutate_emits_session_updated_and_session_info(self) -> None:
        self.sim.set_scenario("canonical_normal")
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client, title="before")
        sid = session["session_id"]

        renamed = await client.call(
            "session.mutate",
            {
                "session_id": sid,
                "request_id": "mut-c1",
                "expected_revision": 0,
                "operation": "rename",
                "payload": {"title": "after"},
            },
        )
        self.assertEqual(renamed["operation"], "rename")
        self.assertEqual(renamed["revision"], 1)
        self.assertEqual(renamed["execution_generation"], 0)
        self.assertEqual(renamed["title"], "after")
        updated = await self.wait_event_type(client, sid, "session.updated")
        self.assertEqual(updated.payload["title"], "after")
        self.assertEqual(updated.payload["revision"], 1)
        self.assertEqual(updated.payload["execution_generation"], 0)
        await self.wait_until(
            lambda: any(
                event.type == "session.info" and event.payload.get("title") == "after"
                for event in self.events_for(client, sid)
            ),
            message="session.info.payload.title",
        )
        info_event = next(
            event
            for event in self.events_for(client, sid, "session.info")
            if event.payload.get("title") == "after"
        )
        self.assertEqual(info_event.payload["stored_session_id"], sid)
        self.assertEqual([event for event in client.events if event.type == "session.title"], [])
        self.assertEqual(updated.raw["admission_id"] if "admission_id" in updated.raw else None, None)

        sidebar = await client.call(
            "session.mutate",
            {
                "session_id": sid,
                "request_id": "mut-c2",
                "expected_revision": 1,
                "operation": "sidebar",
                "payload": {"pinned": True},
            },
        )
        self.assertEqual(sidebar["operation"], "sidebar")
        self.assertTrue(sidebar["pinned"])
        self.assertEqual(sidebar["revision"], 2)
        await self.wait_event_type(client, sid, "session.updated", count=2)

        archive = await client.call(
            "session.mutate",
            {
                "session_id": sid,
                "request_id": "mut-c3",
                "expected_revision": 2,
                "operation": "archive",
                "payload": {"archived": True},
            },
        )
        self.assertTrue(archive["archived"])
        await self.wait_event_type(client, sid, "session.updated", count=3)

        # WS fence error as recorded: 4001 invalid_params + data.fields.
        with self.assertRaises(RpcError) as missing:
            await client.call("session.mutate", {"session_id": sid, "operation": "rename", "payload": {}})
        self.assertEqual(missing.exception.code, 4001)
        self.assertEqual(missing.exception.message, "invalid_params")
        self.assertEqual(
            missing.exception.data,
            {"reason": "invalid_params", "fields": ["request_id", "expected_revision"]},
        )
        with self.assertRaises(RpcError) as conflict:
            await client.call(
                "session.mutate",
                {
                    "session_id": sid,
                    "request_id": "mut-c4",
                    "expected_revision": 0,
                    "operation": "rename",
                    "payload": {"title": "stale"},
                },
            )
        self.assertEqual(conflict.exception.data["reason"], "revision_conflict")


class CanonicalApprovalTest(FixtureTestBase):
    async def wait_event_type(self, client, sid: str, event_type: str, *, count: int = 1, timeout: float = 10.0):
        await self.wait_until(
            lambda: len(self.events_for(client, sid, event_type)) >= count,
            timeout=timeout,
            message="%s #%d for %s" % (event_type, count, sid),
        )
        return self.events_for(client, sid, event_type)[count - 1]

    async def test_approval_request_event_respond_and_settled(self) -> None:
        self.sim.set_scenario("canonical_approval_hold")
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client)
        sid = session["session_id"]
        receipt = await client.call(
            "prompt.submit", {"session_id": sid, "text": "run command", "submission_id": "sub-ap1"}
        )
        request_event = await self.wait_event_type(client, sid, "approval.request")
        payload = request_event.payload
        self.assertEqual(
            set(payload),
            {
                "kind",
                "prompt_id",
                "execution_generation",
                "command",
                "description",
                "choices",
                "runs_on",
                "boundary",
                "why",
                "timeout_s",
                "created_at",
                "deadline_at",
            },
        )
        self.assertEqual(payload["kind"], "approval")
        self.assertEqual(len(payload["prompt_id"]), 32)
        self.assertEqual(payload["execution_generation"], 1)
        self.assertEqual(payload["command"], "rm -rf build")
        self.assertEqual(payload["choices"], ["once", "deny", "session", "always"])
        self.assertEqual(payload["runs_on"], "local")
        self.assertEqual(
            payload["boundary"],
            {
                "host": "tool_host",
                "availability": "verified",
                "mounts": {"scope": "host", "source": "configured"},
                "network": {"policy": "unrestricted", "source": "configured"},
            },
        )
        self.assertIn("smart review", payload["why"])
        self.assertEqual(payload["timeout_s"], 300)
        self.assertGreater(payload["deadline_at"], payload["created_at"])
        self.assertEqual(request_event.raw["admission_id"], receipt["admission_id"])
        self.assertEqual(request_event.raw["execution_generation"], 1)
        self.assertEqual(request_event.raw["authority_epoch"], session["authority_epoch"])

        # Canonical prompts are events, never server->client JSON-RPC requests.
        self.assertEqual(client.server_requests, [])
        snapshot = await client.call("session.resume", {"session_id": sid})
        self.assertTrue(snapshot["running"])
        self.assertEqual(snapshot["open_requests"], [])
        self.assertEqual(len(snapshot["prompts"]), 1)
        prompt = snapshot["prompts"][0]
        self.assertEqual(prompt["kind"], "approval")
        self.assertEqual(prompt["prompt_id"], payload["prompt_id"])
        self.assertEqual(prompt["choices"], ["once", "deny", "session", "always"])
        self.assertEqual(prompt["approval_kind"], "command")
        self.assertEqual(prompt["command"], "rm -rf build")
        self.assertEqual(prompt["runs_on"], "local")
        self.assertTrue(prompt["deadline_at"])
        self.assertEqual(snapshot["pending"][0]["status"], "started")
        self.assertEqual(snapshot["pending"][0]["controls"], [])

        pending = await client.call("approval.pending", {"session_id": sid})
        self.assertEqual(len(pending["approvals"]), 1)
        self.assertEqual(pending["approvals"][0]["prompt_id"], payload["prompt_id"])
        self.assertEqual(pending["approvals"][0]["runs_on"], "local")
        self.assertTrue(
            (await client.call("approval.received", {"session_id": sid, "request_id": payload["prompt_id"]}))[
                "acknowledged"
            ]
        )

        with self.assertRaises(RpcError) as bad_gen:
            await client.call(
                "approval.respond",
                {
                    "session_id": sid,
                    "execution_generation": 99,
                    "prompt_id": payload["prompt_id"],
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
                    "execution_generation": 1,
                    "prompt_id": payload["prompt_id"],
                    "choice": "maybe",
                },
            )
        self.assertEqual(bad_choice.exception.data["reason"], "invalid_choice")

        answered = await client.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": 1,
                "prompt_id": payload["prompt_id"],
                "choice": "once",
            },
        )
        self.assertEqual(answered, {"status": "resolved", "prompt_id": payload["prompt_id"]})
        events = await self.wait_complete(client, sid)
        settled = await self.wait_event_type(client, sid, "approval.settled")
        self.assertEqual(
            settled.payload,
            {"prompt_id": payload["prompt_id"], "execution_generation": 1},
        )
        self.assertEqual(settled.raw["admission_id"], receipt["admission_id"])
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertFalse(tool_complete.payload["is_error"])
        self.assertTrue(tool_complete.payload["result"]["ok"])
        self.assertEqual(tool_complete.payload["result"]["choice"], "once")
        self.assertIn("approved", tool_complete.payload["result"]["approval"])
        complete = events[-1].payload
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(complete["outcome"], "completed")
        self.assertEqual(complete["text"], "审批已通过，命令执行完成。")
        types = [event.type for event in events]
        self.assertLess(types.index("approval.request"), types.index("approval.settled"))
        self.assertLess(types.index("approval.settled"), types.index("tool.complete"))
        self.assertNotIn("request.cancel", types)
        self.assertNotIn("approval.cancelled", types)
        self.assertEqual(client.server_requests, [])

        after = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(after["prompts"], [])
        self.assertEqual(after["open_requests"], [])
        self.assertFalse(after["running"])
        self.assertEqual((await client.call("approval.pending", {"session_id": sid}))["approvals"], [])
        again = await client.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": 1,
                "prompt_id": payload["prompt_id"],
                "choice": "deny",
            },
        )
        self.assertEqual(again["status"], "already_resolved")

    async def test_approval_deny(self) -> None:
        self.sim.set_scenario("canonical_approval_hold")
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client)
        sid = session["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "danger"})
        request_event = await self.wait_event_type(client, sid, "approval.request")
        prompt_id = request_event.payload["prompt_id"]
        await client.call(
            "approval.respond",
            {"session_id": sid, "execution_generation": 1, "prompt_id": prompt_id, "choice": "deny"},
        )
        events = await self.wait_complete(client, sid)
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertTrue(tool_complete.payload["is_error"])
        self.assertTrue(tool_complete.payload["result"]["denied"])
        self.assertIn("denied", tool_complete.payload["result"]["approval"])
        complete = events[-1].payload
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(complete["outcome"], "completed")
        self.assertEqual(complete["text"], "审批被拒绝，未执行命令。")

    async def test_approval_timeout_and_cancel_settle_without_legacy_events(self) -> None:
        for scenario, expected_error in (
            ("canonical_approval_timeout", "approval_timeout"),
            ("canonical_approval_cancel", "approval_cancelled"),
        ):
            self.sim.set_scenario(scenario)
            client = await self.connect()
            await self.wait_ready(client)
            session = await self.create_session(client)
            sid = session["session_id"]
            await client.call("prompt.submit", {"session_id": sid, "text": "wait"})
            events = await self.wait_complete(client, sid)
            types = [event.type for event in events]
            self.assertEqual(
                types,
                [
                    "message.start",
                    "tool.start",
                    "approval.request",
                    "approval.settled",
                    "tool.complete",
                    "message.complete",
                ],
            )
            self.assertNotIn("request.cancel", types)
            self.assertNotIn("approval.cancelled", types)
            self.assertEqual(client.server_requests, [])
            request_event = next(event for event in events if event.type == "approval.request")
            settled = next(event for event in events if event.type == "approval.settled")
            self.assertEqual(
                settled.payload,
                {
                    "prompt_id": request_event.payload["prompt_id"],
                    "execution_generation": request_event.payload["execution_generation"],
                },
            )
            tool_complete = next(event for event in events if event.type == "tool.complete")
            self.assertTrue(tool_complete.payload["is_error"])
            self.assertTrue(tool_complete.payload["result"]["cancelled"])
            complete = events[-1].payload
            self.assertEqual(complete["status"], "interrupted")
            self.assertEqual(complete["outcome"], "cancelled")
            self.assertNotIn("partial", complete)
            self.assertEqual(complete["error"], expected_error)
            self.assertFalse(complete["persisted_turn"]["complete"])
            self.assertEqual(complete["text"], "")
            self.assertEqual(complete["content"], "")
            resumed = await client.call("session.resume", {"session_id": sid})
            self.assertEqual(resumed["prompts"], [])
            self.assertEqual(resumed["open_requests"], [])
            self.assertFalse(resumed["running"])
            await client.close()

    async def test_multi_viewer_settled_and_single_resolution(self) -> None:
        self.sim.set_scenario("canonical_approval_hold")
        viewer_a = await self.connect()
        await self.wait_ready(viewer_a)
        session = await self.create_session(viewer_a)
        sid = session["session_id"]
        await viewer_a.call("prompt.submit", {"session_id": sid, "text": "two viewers"})
        request_event = await self.wait_event_type(viewer_a, sid, "approval.request")
        payload = request_event.payload

        # Second viewer attaches while the prompt is open.
        viewer_b = await self.connect()
        await self.wait_ready(viewer_b)
        snapshot_b = await viewer_b.call("session.resume", {"session_id": sid})
        self.assertEqual(len(snapshot_b["prompts"]), 1)
        self.assertEqual(snapshot_b["prompts"][0]["prompt_id"], payload["prompt_id"])
        self.assertTrue(snapshot_b["running"])
        await asyncio.sleep(0.05)
        self.assertEqual(self.events_for(viewer_b, sid, "approval.request"), [])
        self.assertEqual(self.events_for(viewer_b, sid, "approval.settled"), [])

        # Viewer A answers; BOTH viewers receive approval.settled + tool.complete + complete.
        await viewer_a.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": payload["execution_generation"],
                "prompt_id": payload["prompt_id"],
                "choice": "once",
            },
        )
        settled_a = await self.wait_event_type(viewer_a, sid, "approval.settled")
        settled_b = await self.wait_event_type(viewer_b, sid, "approval.settled")
        self.assertEqual(
            settled_a.payload,
            {"prompt_id": payload["prompt_id"], "execution_generation": payload["execution_generation"]},
        )
        self.assertEqual(settled_b.payload, settled_a.payload)
        self.assertEqual(settled_b.seq, settled_a.seq)
        await self.wait_complete(viewer_a, sid)
        await self.wait_complete(viewer_b, sid)
        for viewer in (viewer_a, viewer_b):
            types = [event.type for event in self.events_for(viewer, sid)]
            self.assertIn("approval.settled", types)
            self.assertIn("tool.complete", types)
            self.assertEqual(types[-1], "message.complete")
        for event in self.events_for(viewer_b, sid, "message.complete"):
            self.assertEqual(event.payload["outcome"], "completed")

        # Viewer B answering afterwards is rejected as already resolved; card stayed cleared.
        again = await viewer_b.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": payload["execution_generation"],
                "prompt_id": payload["prompt_id"],
                "choice": "deny",
            },
        )
        self.assertEqual(again["status"], "already_resolved")
        final = await viewer_b.call("session.resume", {"session_id": sid})
        self.assertEqual(final["prompts"], [])
        self.assertEqual(final["open_requests"], [])
        self.assertEqual((await viewer_a.call("approval.pending", {"session_id": sid}))["approvals"], [])

    async def test_approval_reconnect_replay_and_interrupt(self) -> None:
        self.sim.set_scenario("canonical_approval_hold")
        first = await self.connect()
        await self.wait_ready(first)
        session = await self.create_session(first)
        sid = session["session_id"]
        epoch = session["replay_epoch"]
        await first.call("prompt.submit", {"session_id": sid, "text": "approval reconnect"})
        request_event = await self.wait_event_type(first, sid, "approval.request")
        payload = request_event.payload
        seq_before_request = request_event.seq - 1
        await first.close()
        await asyncio.sleep(0.1)

        second = await self.connect()
        await self.wait_ready(second)
        # Folded handshake replays the approval.request event; canonical prompts are NOT
        # server->client requests, so open_requests stays empty (real 1.1.0 recording had
        # open_requests: [] whenever nothing legacy was pending).
        hello = await second.call(
            "client.hello",
            {
                "capabilities": {"server_requests": True},
                "watermarks": {sid: seq_before_request},
                "session_epochs": {sid: epoch},
            },
        )
        replay = hello["per_session_replay"][0]
        self.assertFalse(replay["snapshot_required"])
        self.assertEqual([item["type"] for item in replay["events"]], ["approval.request"])
        self.assertEqual(hello["open_requests"], [])
        direct = await second.call(
            "session.events.since",
            {"session_id": sid, "last_sequence": seq_before_request, "replay_epoch": epoch},
        )
        self.assertEqual([item["type"] for item in direct["events"]], ["approval.request"])
        self.assertEqual(direct["open_requests"], [])

        # Snapshot restores the pending prompt; client re-renders it from prompts (no re-emit).
        resumed = await second.call("session.resume", {"session_id": sid})
        self.assertTrue(resumed["running"])
        self.assertEqual(resumed["prompts"][0]["prompt_id"], payload["prompt_id"])
        self.assertEqual(resumed["open_requests"], [])
        pending = await second.call("approval.pending", {"session_id": sid})
        self.assertEqual(pending["approvals"][0]["prompt_id"], payload["prompt_id"])

        answered = await second.call(
            "approval.respond",
            {
                "session_id": sid,
                "execution_generation": payload["execution_generation"],
                "prompt_id": payload["prompt_id"],
                "choice": "session",
            },
        )
        self.assertEqual(answered["status"], "resolved")
        events = await self.wait_complete(second, sid)
        self.assertIn("approval.settled", [event.type for event in events])
        self.assertEqual(events[-1].payload["outcome"], "completed")

        # Interrupt while canonical approval is pending: settled (inferred from docs 03) +
        # tool.complete(cancelled) + message.complete(interrupted); no legacy cancel events.
        await second.call("prompt.submit", {"session_id": sid, "text": "interrupt approval"})
        # The second connection only saw messages after it attached, so the second turn's
        # approval.request is the first one in its own event log.
        request2 = await self.wait_event_type(second, sid, "approval.request", count=1)
        generation = request2.payload["execution_generation"]
        handle = await second.call(
            "session.interrupt", {"session_id": sid, "execution_generation": generation}
        )
        self.assertEqual(handle["execution_state"], "waiting")
        await self.wait_complete(second, sid, min_count=2)
        events2 = [
            event
            for event in self.events_for(second, sid)
            if event.seq >= request2.seq
        ]
        self.assertEqual(
            [event.type for event in events2],
            ["approval.request", "approval.settled", "tool.complete", "message.complete"],
        )
        self.assertNotIn("request.cancel", [event.type for event in events2])
        self.assertNotIn("approval.cancelled", [event.type for event in events2])
        complete2 = events2[-1].payload
        self.assertEqual(complete2["status"], "interrupted")
        self.assertEqual(complete2["outcome"], "cancelled")
        self.assertNotIn("error", complete2)
        self.assertNotIn("partial", complete2)
        self.assertEqual(
            events2[1].payload,
            {"prompt_id": request2.payload["prompt_id"], "execution_generation": generation},
        )
        final = await second.call("session.resume", {"session_id": sid})
        self.assertEqual(final["prompts"], [])
        self.assertEqual(final["open_requests"], [])


class CanonicalClarifyTest(FixtureTestBase):
    async def wait_event_type(self, client, sid: str, event_type: str, *, count: int = 1, timeout: float = 10.0):
        await self.wait_until(
            lambda: len(self.events_for(client, sid, event_type)) >= count,
            timeout=timeout,
            message="%s #%d for %s" % (event_type, count, sid),
        )
        return self.events_for(client, sid, event_type)[count - 1]

    async def test_clarify_request_flat_respond_and_settled(self) -> None:
        self.sim.set_scenario("canonical_clarify_hold")
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client)
        sid = session["session_id"]
        receipt = await client.call(
            "prompt.submit", {"session_id": sid, "text": "ask me", "submission_id": "sub-cl1"}
        )
        request_event = await self.wait_event_type(client, sid, "clarify.request")
        payload = request_event.payload
        self.assertEqual(
            set(payload),
            {
                "kind",
                "prompt_id",
                "execution_generation",
                "question",
                "choices",
                "multi_select",
                "timeout_s",
                "created_at",
                "deadline_at",
            },
        )
        self.assertEqual(payload["kind"], "clarify")
        self.assertEqual(len(payload["prompt_id"]), 10)
        self.assertEqual(payload["execution_generation"], 1)
        self.assertEqual(payload["question"], "选择部署环境")
        self.assertEqual(payload["choices"], ["staging", "production"])
        self.assertFalse(payload["multi_select"])
        self.assertEqual(payload["timeout_s"], 90)
        self.assertGreater(payload["deadline_at"], payload["created_at"])
        self.assertEqual(request_event.raw["admission_id"], receipt["admission_id"])
        self.assertEqual(client.server_requests, [])

        snapshot = await client.call("session.resume", {"session_id": sid})
        self.assertEqual(snapshot["open_requests"], [])
        self.assertEqual(len(snapshot["prompts"]), 1)
        prompt = snapshot["prompts"][0]
        self.assertEqual(prompt["kind"], "clarify")
        self.assertEqual(prompt["prompt_id"], payload["prompt_id"])
        self.assertEqual(prompt["question"], "选择部署环境")
        self.assertEqual(prompt["choices"], ["staging", "production"])
        self.assertFalse(prompt["multi_select"])

        with self.assertRaises(RpcError) as bad_gen:
            await client.call(
                "clarify.respond",
                {
                    "session_id": sid,
                    "execution_generation": 99,
                    "prompt_id": payload["prompt_id"],
                    "answer": "staging",
                },
            )
        self.assertEqual(bad_gen.exception.data["reason"], "execution_generation_mismatch")

        answered = await client.call(
            "clarify.respond",
            {
                "session_id": sid,
                "execution_generation": 1,
                "prompt_id": payload["prompt_id"],
                "answer": "staging",
            },
        )
        self.assertEqual(answered, {"status": "resolved", "prompt_id": payload["prompt_id"]})
        events = await self.wait_complete(client, sid)
        settled = await self.wait_event_type(client, sid, "clarify.settled")
        self.assertEqual(
            settled.payload,
            {"prompt_id": payload["prompt_id"], "execution_generation": 1},
        )
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertFalse(tool_complete.payload["is_error"])
        # Recorded clarify tool result shape.
        self.assertEqual(
            tool_complete.payload["result"],
            {
                "responses": [
                    {
                        "question": "选择部署环境",
                        "choices_offered": ["staging", "production"],
                        "status": "answered",
                        "user_response": "staging",
                    }
                ],
                "outcome": "submitted",
            },
        )
        complete = events[-1].payload
        self.assertEqual(complete["status"], "complete")
        self.assertEqual(complete["outcome"], "completed")
        self.assertEqual(complete["text"], "已收到你的回答。")
        types = [event.type for event in events]
        self.assertEqual(
            types[:5],
            ["message.start", "tool.start", "clarify.request", "clarify.settled", "tool.complete"],
        )
        self.assertTrue(types[5:-1])
        self.assertTrue(all(kind == "message.delta" for kind in types[5:-1]))
        self.assertEqual(types[-1], "message.complete")
        self.assertLess(types.index("clarify.request"), types.index("clarify.settled"))
        self.assertLess(types.index("clarify.settled"), types.index("tool.complete"))
        self.assertNotIn("request.cancel", types)
        self.assertNotIn("approval.cancelled", types)

        # Second turn answers through clarify.lock using the prompt_id as request_id.
        await client.call("prompt.submit", {"session_id": sid, "text": "ask again"})
        second = await self.wait_event_type(client, sid, "clarify.request", count=2)
        lock = await client.call(
            "clarify.lock",
            {
                "request_id": second.payload["prompt_id"],
                "question_id": "q1",
                "answer": "production",
            },
        )
        self.assertEqual(lock["status"], "ok")
        self.assertEqual(lock["remaining"], [])
        await self.wait_complete(client, sid, min_count=2)
        await self.wait_event_type(client, sid, "clarify.settled", count=2)
        tool_completes = self.events_for(client, sid, "tool.complete")
        self.assertEqual(
            tool_completes[-1].payload["result"]["responses"][0]["user_response"], "production"
        )
        expired = await client.call(
            "clarify.lock",
            {
                "request_id": second.payload["prompt_id"],
                "question_id": "q1",
                "answer": "staging",
            },
        )
        self.assertEqual(expired["status"], "expired")
        again = await client.call(
            "clarify.respond",
            {
                "session_id": sid,
                "execution_generation": second.payload["execution_generation"],
                "prompt_id": second.payload["prompt_id"],
                "answer": "staging",
            },
        )
        self.assertEqual(again["status"], "already_resolved")

    async def test_clarify_timeout_and_cancel(self) -> None:
        for scenario, expected_error in (
            ("canonical_clarify_timeout", "clarify_timeout"),
            ("canonical_clarify_cancel", "clarify_cancelled"),
        ):
            self.sim.set_scenario(scenario)
            client = await self.connect()
            await self.wait_ready(client)
            session = await self.create_session(client)
            sid = session["session_id"]
            await client.call("prompt.submit", {"session_id": sid, "text": "timeout"})
            events = await self.wait_complete(client, sid)
            types = [event.type for event in events]
            self.assertEqual(
                types,
                [
                    "message.start",
                    "tool.start",
                    "clarify.request",
                    "clarify.settled",
                    "tool.complete",
                    "message.complete",
                ],
            )
            self.assertNotIn("request.cancel", types)
            self.assertNotIn("approval.cancelled", types)
            self.assertEqual(client.server_requests, [])
            tool_complete = next(event for event in events if event.type == "tool.complete")
            self.assertTrue(tool_complete.payload["result"]["cancelled"])
            complete = events[-1].payload
            self.assertEqual(complete["status"], "interrupted")
            self.assertEqual(complete["outcome"], "cancelled")
            self.assertEqual(complete["error"], expected_error)
            self.assertNotIn("partial", complete)
            self.assertFalse(complete["persisted_turn"]["complete"])
            resumed = await client.call("session.resume", {"session_id": sid})
            self.assertEqual(resumed["prompts"], [])
            self.assertEqual(resumed["open_requests"], [])
            await client.close()


class CanonicalSegmentAndResumeTest(FixtureTestBase):
    async def test_segment_boundary_and_delta_dedupe_keys(self) -> None:
        self.sim.set_scenario("canonical_segment_boundary")
        expected = self.sim.scenario.reply_text
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client)
        sid = session["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "segment"})
        events = await self.wait_complete(client, sid)
        start = events[0]
        turn_id = start.payload["turn_id"]
        self.assertEqual(start.payload, {"turn_id": turn_id})

        boundary = next(event for event in events if event.type == "message.delta")
        self.assertEqual(
            boundary.payload, {"text": None, "turn_id": turn_id, "segment": 0, "offset": 0}
        )
        types = [event.type for event in events]
        self.assertEqual(
            types[:4], ["message.start", "message.delta", "tool.start", "tool.complete"]
        )
        tool_complete = next(event for event in events if event.type == "tool.complete")
        self.assertFalse(tool_complete.payload["is_error"])

        reply_deltas = [
            event for event in events
            if event.type == "message.delta" and event.payload["text"] is not None
        ]
        self.assertTrue(reply_deltas)
        running = 0
        for delta in reply_deltas:
            self.assertEqual(delta.payload["turn_id"], turn_id)
            self.assertEqual(delta.payload["segment"], 1)
            self.assertEqual(delta.payload["offset"], running)
            running += len(delta.payload["text"].encode("utf-16-le")) // 2
        self.assertEqual("".join(delta.payload["text"] for delta in reply_deltas), expected)
        complete = events[-1].payload
        self.assertEqual(complete["text"], expected)
        self.assertEqual(complete["outcome"], "completed")

        # Client-side dedupe by (turn_id, segment, offset): a replayed window (or a duplicate
        # frame) must not duplicate text; a newer offset extends the segment.
        applied: dict[tuple, str] = {}
        cursors: dict[tuple, int] = {}

        def admit(event) -> None:
            payload = event.payload
            if event.type != "message.delta" or payload.get("text") is None:
                return
            key = (payload["turn_id"], payload["segment"])
            end = payload["offset"] + len(payload["text"].encode("utf-16-le")) // 2
            if end <= cursors.get(key, 0):
                return
            start_units = cursors.get(key, 0)
            skip = max(0, start_units - payload["offset"])
            # skip is in UTF-16 units; fixture chunks are BMP text so chars == units
            if skip:
                cursor_end = start_units
                taken = 0
                piece = ""
                for ch in payload["text"]:
                    if taken >= skip:
                        piece += ch
                    taken += len(ch.encode("utf-16-le")) // 2
                text = piece
                del cursor_end
            else:
                text = payload["text"]
            applied[key] = applied.get(key, "") + text
            cursors[key] = end

        for event in reply_deltas:
            admit(event)
        # Replay the same deltas a second time (reconnect overlap): nothing changes.
        for event in reply_deltas:
            admit(event)
        key = (turn_id, 1)
        self.assertEqual(applied[key], expected)
        self.assertEqual(cursors[key], len(expected.encode("utf-16-le")) // 2)

    async def test_running_resume_pending_started_without_inflight(self) -> None:
        self.sim.set_scenario("canonical_slow_stream")
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(
            client, client={"name": "nexus-ios", "version": "0.1", "kind": "mobile"}
        )
        sid = session["session_id"]
        await client.call(
            "prompt.submit", {"session_id": sid, "text": "running", "submission_id": "sub-run1"}
        )
        await self.wait_until(
            lambda: len(self.events_for(client, sid, "message.delta")) >= 1,
            message="first delta",
        )
        snap = await client.call("session.resume", {"session_id": sid})
        self.assertTrue(snap["running"])
        self.assertEqual(snap["open_requests"], [])
        self.assertEqual(snap["prompts"], [])
        for key in ("inflight", "queued", "pending_approval"):
            self.assertNotIn(key, snap)
        self.assertEqual(len(snap["pending"]), 1)
        entry = snap["pending"][0]
        self.assertEqual(
            set(entry),
            {
                "admission_id",
                "ref",
                "sequence",
                "status",
                "outcome",
                "authority_epoch",
                "execution_generation",
                "input_id",
                "text",
                "controls",
                "steering",
                "client",
                "automation",
                "display_kind",
                "detached_hold",
            },
        )
        self.assertEqual(entry["status"], "started")
        self.assertIsNone(entry["outcome"])
        self.assertEqual(entry["execution_generation"], 1)
        self.assertEqual(entry["input_id"], "sub-run1")
        self.assertEqual(entry["text"], "running")
        self.assertEqual(entry["controls"], [])
        self.assertFalse(entry["steering"])
        self.assertEqual(entry["client"], {"name": "nexus-ios", "version": "0.1", "kind": "mobile"})
        self.assertFalse(entry["automation"])
        self.assertIsNone(entry["display_kind"])
        self.assertIsNone(entry["detached_hold"])
        self.assertEqual(len(snap["messages"]), 1)
        self.assertEqual(snap["messages"][0]["role"], "user")
        self.assertEqual(snap["messages"][0]["content"], "running")

        handle = await client.call(
            "session.interrupt",
            {"session_id": sid, "execution_generation": snap["execution_generation"]},
        )
        self.assertEqual(handle["execution_state"], "running")
        events = await self.wait_complete(client, sid)
        self.assertEqual(events[-1].payload["status"], "interrupted")
        self.assertEqual(events[-1].payload["outcome"], "cancelled")
        final = await client.call("session.resume", {"session_id": sid})
        self.assertFalse(final["running"])
        self.assertEqual(final["pending"], [])
        self.assertEqual(final["prompts"], [])

    async def test_canonical_legacy_compat_override_adds_fields(self) -> None:
        self.sim.set_scenario("canonical_normal", {"compat_resume_fields": True})
        client = await self.connect()
        await self.wait_ready(client)
        session = await self.create_session(client)
        snap = await client.call("session.resume", {"session_id": session["session_id"]})
        for key in ("inflight", "queued", "pending_approval"):
            self.assertIn(key, snap)
        self.assertIsNone(snap["inflight"])
        self.assertEqual(snap["queued"], [])
        self.assertEqual(snap["pending_approval"], [])


if __name__ == "__main__":
    unittest.main()
