"""REST, pairing, scenario control, scenario-file and CLI smoke tests for the fixture."""

from __future__ import annotations

import asyncio
import hashlib
import json
import os
import socket
import sys
import tempfile
import unittest

from fixture_base import FixtureTestBase, TOKEN

from hermes_gateway_fixture import FixtureClient, http_request
from hermes_gateway_fixture.scenarios import SCENARIOS, get_scenario, load_scenario_file

PAIR_PATH = "/api/plugins/hermes-mobile-app-connector/pair"


class RestTest(FixtureTestBase):
    async def test_public_probes_and_bearer_auth(self) -> None:
        port = self.sim.port
        health = await http_request(port, "GET", "/api/health")
        self.assertEqual(health.status, 200, health.body)
        body = health.json()
        self.assertTrue(body["ok"])
        self.assertTrue(body["auth_required"])
        self.assertIn("version", body)
        self.assertIn("commit", body)

        status = await http_request(port, "GET", "/api/status")
        self.assertEqual(status.status, 200, status.body)
        status_body = status.json()
        for key in ("version", "gateway_state", "active_sessions", "auth_required", "auth_providers"):
            self.assertIn(key, status_body)
        self.assertEqual(status_body["gateway_state"], "running")
        self.assertEqual(status_body["active_sessions"], 0)
        self.assertTrue(status_body["auth_required"])

        defaults = await http_request(port, "GET", "/api/config/defaults")
        self.assertEqual(defaults.status, 200)
        model_info = await http_request(port, "GET", "/api/model/info")
        self.assertEqual(model_info.status, 200)
        self.assertEqual(model_info.json()["model"], "fixture-model")

        # Protected endpoints: missing / wrong / malformed credentials => 401 JSON {"detail"}.
        for headers in (None, {"Authorization": "Bearer wrong"}, {"Authorization": "Basic abc"}):
            response = await http_request(port, "GET", "/api/model/options", headers=headers)
            self.assertEqual(response.status, 401, headers)
            self.assertEqual(response.json()["detail"], "Unauthorized")
            self.assertIn("www-authenticate", response.headers)
        wrong_session = await http_request(
            port, "GET", "/api/model/options", headers={"X-Hermes-Session-Token": "wrong"}
        )
        self.assertEqual(wrong_session.status, 401)

        options = await http_request(port, "GET", "/api/model/options", token=TOKEN)
        self.assertEqual(options.status, 200, options.body)
        payload = options.json()
        self.assertEqual(payload["provider"], "fixture")
        self.assertEqual(payload["model"], "fixture-model")
        provider = payload["providers"][0]
        self.assertEqual(provider["slug"], "fixture")
        self.assertIn("fixture-model", [item["id"] for item in provider["models"]])

        # Loopback session-token header form (X-Hermes-Session-Token) is accepted too.
        header_auth = await http_request(
            port, "GET", "/api/model/options", headers={"X-Hermes-Session-Token": TOKEN}
        )
        self.assertEqual(header_auth.status, 200)
        # Query-string token is not accepted on REST.
        query_auth = await http_request(port, "GET", "/api/model/options?token=" + TOKEN)
        self.assertEqual(query_auth.status, 401)

        skills = await http_request(port, "GET", "/api/skills", token=TOKEN)
        self.assertEqual(skills.status, 200, skills.body)
        self.assertIsInstance(skills.json(), list)
        self.assertEqual(skills.json()[0]["name"], "fixture-skill")

        me = await http_request(port, "GET", "/api/auth/me", token=TOKEN)
        self.assertEqual(me.status, 200)
        self.assertEqual(me.json()["provider"], "session-token")
        self.assertEqual((await http_request(port, "GET", "/api/auth/me")).status, 401)

        jobs = await http_request(port, "GET", "/api/cron/jobs", token=TOKEN)
        self.assertEqual(jobs.status, 200, jobs.body)
        self.assertEqual(jobs.json()[0]["id"], "fixture-job-1")
        one = await http_request(port, "GET", "/api/cron/jobs/fixture-job-1", token=TOKEN)
        self.assertEqual(one.status, 200)
        created = await http_request(
            port,
            "POST",
            "/api/cron/jobs",
            token=TOKEN,
            body={"name": "New Job", "schedule": "*/5 * * * *", "prompt": "ping"},
        )
        self.assertEqual(created.status, 200, created.body)
        new_job = created.json()
        self.assertEqual(new_job["name"], "New Job")
        self.assertIn(new_job["id"], [job["id"] for job in (await http_request(port, "GET", "/api/cron/jobs", token=TOKEN)).json()])
        runs = await http_request(port, "GET", "/api/cron/jobs/fixture-job-1/runs", token=TOKEN)
        self.assertEqual(runs.status, 200)
        self.assertEqual(runs.json()["runs"], [])
        self.assertEqual(
            (await http_request(port, "GET", "/api/cron/jobs/nope", token=TOKEN)).status, 404
        )
        self.assertEqual(
            (await http_request(port, "POST", "/api/cron/jobs", body={"name": "x"})).status, 401
        )
        self.assertEqual((await http_request(port, "GET", "/api/nope", token=TOKEN)).status, 404)

    async def test_pair_endpoints(self) -> None:
        port = self.sim.port
        unpaired = await http_request(port, "GET", PAIR_PATH, token=TOKEN)
        self.assertEqual(unpaired.status, 200, unpaired.body)
        self.assertEqual(
            unpaired.json(),
            {"paired": False, "install_id": None, "relay_url": None, "source": None, "notifications_ready": False},
        )
        self.assertEqual((await http_request(port, "GET", PAIR_PATH)).status, 401)

        # Non-JSON content type => 415.
        not_json = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            headers={"Content-Type": "text/plain"},
            body=json.dumps({"relay_url": "https://relay.example.com"}),
        )
        self.assertEqual(not_json.status, 415)
        self.assertIn("Content-Type: application/json", not_json.json()["detail"])

        # Invalid relay_url / install_key => 400 naming the field, never echoing the value.
        bad_relay = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            body={"relay_url": "http://relay.example.com:9999"},
        )
        self.assertEqual(bad_relay.status, 400)
        self.assertIn("relay_url", bad_relay.json()["detail"])
        self.assertNotIn("relay.example.com", bad_relay.json()["detail"])
        query_relay = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            body={"relay_url": "https://relay.example.com/path?x=1"},
        )
        self.assertEqual(query_relay.status, 400)
        self.assertIn("relay_url", query_relay.json()["detail"])
        bad_key = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            body={"relay_url": "https://relay.example.com", "install_key": "too-short-key"},
        )
        self.assertEqual(bad_key.status, 400)
        self.assertIn("install_key", bad_key.json()["detail"])
        self.assertNotIn("too-short-key", bad_key.json()["detail"])
        bad_body = await http_request(
            port, "POST", PAIR_PATH, token=TOKEN, headers={"Content-Type": "application/json"}, body="[1,2]"
        )
        self.assertEqual(bad_body.status, 400)

        install_key = "A" * 40
        paired = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            body={"relay_url": "https://relay.example.com/base", "install_key": install_key},
        )
        self.assertEqual(paired.status, 200, paired.body)
        body = paired.json()
        self.assertEqual(body["install_key"], install_key)
        self.assertEqual(body["install_id"], hashlib.sha256(install_key.encode()).hexdigest())
        self.assertTrue(body["preview_key"])
        self.assertEqual(body["source"], "plugin")
        self.assertTrue(body["notifications_ready"])
        self.assertEqual(body["relay_url"], "https://relay.example.com/base")

        status = await http_request(port, "GET", PAIR_PATH, token=TOKEN)
        status_body = status.json()
        self.assertTrue(status_body["paired"])
        self.assertEqual(status_body["install_id"], body["install_id"])
        self.assertEqual(status_body["source"], "plugin")
        self.assertNotIn("install_key", status_body)
        self.assertNotIn("preview_key", status_body)
        self.assertNotIn(install_key, status.text if hasattr(status, "text") else status.body.decode())

        # Already paired with a different key => 409; same key may update the relay_url.
        conflict = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            body={"relay_url": "https://relay.example.com/base", "install_key": "B" * 40},
        )
        self.assertEqual(conflict.status, 409)
        same = await http_request(
            port,
            "POST",
            PAIR_PATH,
            token=TOKEN,
            body={"relay_url": "https://relay2.example.com", "install_key": install_key},
        )
        self.assertEqual(same.status, 200, same.body)
        self.assertEqual(same.json()["relay_url"], "https://relay2.example.com")
        self.assertEqual(same.json()["install_id"], body["install_id"])

        # DELETE only clears the in-memory pairing; GET reports unpaired afterwards.
        deleted = await http_request(port, "DELETE", PAIR_PATH, token=TOKEN)
        self.assertEqual(deleted.status, 200)
        self.assertFalse(deleted.json()["paired"])
        self.assertEqual((await http_request(port, "GET", PAIR_PATH, token=TOKEN)).json()["paired"], False)

        # Omitted install_key mints a URL-safe key; http:// on loopback is accepted.
        minted = await http_request(
            port, "POST", PAIR_PATH, token=TOKEN, body={"relay_url": "http://127.0.0.1:9999"}
        )
        self.assertEqual(minted.status, 200, minted.body)
        self.assertGreaterEqual(len(minted.json()["install_key"]), 32)
        self.assertEqual(minted.json()["source"], "plugin")
        await http_request(port, "DELETE", PAIR_PATH, token=TOKEN)

    async def test_rest_session_patch_and_409_switch(self) -> None:
        port = self.sim.port
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client, title="REST")
        sid = snapshot["session_id"]

        # Legacy (no fence) write is accepted while the switch is off.
        legacy = await http_request(
            port, "PATCH", "/api/sessions/" + sid, token=TOKEN, body={"title": "legacy rename"}
        )
        self.assertEqual(legacy.status, 200, legacy.body)
        self.assertEqual(legacy.json()["revision"], 1)
        self.assertEqual(legacy.json()["title"], "legacy rename")

        # Turn on 409 client_upgrade_required via the control endpoint.
        switched = await self.set_scenario_http("client_upgrade_required")
        self.assertEqual(switched.status, 200, switched.body)
        self.assertTrue(switched.json()["config"]["client_upgrade_required"])

        refused = await http_request(
            port, "PATCH", "/api/sessions/" + sid, token=TOKEN, body={"title": "old client"}
        )
        self.assertEqual(refused.status, 409, refused.body)
        # Recorded 1.1.0 detail: "client_upgrade_required: this app is out of sync ...".
        self.assertTrue(refused.json()["detail"].startswith("client_upgrade_required: "))
        self.assertIn("out of sync", refused.json()["detail"])
        only_request_id = await http_request(
            port,
            "PATCH",
            "/api/sessions/" + sid,
            token=TOKEN,
            body={"title": "old client", "request_id": "rest-1"},
        )
        self.assertEqual(only_request_id.status, 409)
        self.assertTrue(only_request_id.json()["detail"].startswith("client_upgrade_required: "))

        fenced = await http_request(
            port,
            "PATCH",
            "/api/sessions/" + sid,
            token=TOKEN,
            body={"title": "fenced rename", "request_id": "rest-1", "expected_revision": 1},
        )
        self.assertEqual(fenced.status, 200, fenced.body)
        self.assertEqual(fenced.json()["revision"], 2)
        self.assertEqual(fenced.json()["title"], "fenced rename")
        retry = await http_request(
            port,
            "PATCH",
            "/api/sessions/" + sid,
            token=TOKEN,
            body={"title": "ignored", "request_id": "rest-1", "expected_revision": 1},
        )
        self.assertEqual(retry.status, 200)
        self.assertEqual(retry.json()["title"], "fenced rename")
        self.assertEqual(retry.json()["revision"], 2)
        stale = await http_request(
            port,
            "PATCH",
            "/api/sessions/" + sid,
            token=TOKEN,
            body={"title": "stale", "request_id": "rest-2", "expected_revision": 1},
        )
        self.assertEqual(stale.status, 409)
        self.assertEqual(stale.json()["detail"], "revision_conflict")

        # Auth still wins over the 409 switch.
        unauth = await http_request(port, "PATCH", "/api/sessions/" + sid, body={"title": "x"})
        self.assertEqual(unauth.status, 401)
        missing = await http_request(
            port,
            "PATCH",
            "/api/sessions/sess-missing",
            token=TOKEN,
            body={"title": "x", "request_id": "r", "expected_revision": 0},
        )
        self.assertEqual(missing.status, 404)

        # Canonical wire enforces the fence by default (real 1.1.0), no switch needed.
        self.assertEqual((await self.set_scenario_http("canonical_normal")).status, 200)
        canon_refused = await http_request(
            port, "PATCH", "/api/sessions/" + sid, token=TOKEN, body={"title": "legacy write"}
        )
        self.assertEqual(canon_refused.status, 409, canon_refused.body)
        self.assertTrue(canon_refused.json()["detail"].startswith("client_upgrade_required: "))
        canon_ok = await http_request(
            port,
            "PATCH",
            "/api/sessions/" + sid,
            token=TOKEN,
            body={"title": "canonical rename", "request_id": "rest-c1", "expected_revision": 2},
        )
        self.assertEqual(canon_ok.status, 200, canon_ok.body)
        self.assertEqual(canon_ok.json()["revision"], 3)
        await self.set_scenario_http("normal")

    async def test_scenario_control_endpoint_and_effect(self) -> None:
        port = self.sim.port
        current = await http_request(port, "GET", "/__fixture/scenario")
        self.assertEqual(current.status, 200)
        self.assertEqual(current.json()["name"], "normal")

        switched = await self.set_scenario_http("slow_stream")
        self.assertEqual(switched.status, 200, switched.body)
        config = switched.json()["config"]
        self.assertEqual(switched.json()["name"], "slow_stream")
        self.assertEqual(config["chunk_delay_ms"], 60)
        self.assertEqual(config["chunk_size"], 2)
        self.assertEqual((await http_request(port, "GET", "/__fixture/scenario")).json()["name"], "slow_stream")

        # The runtime switch changes the next turn's streaming shape.
        client = await self.connect()
        await self.wait_ready(client)
        snapshot = await self.create_session(client)
        sid = snapshot["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "runtime switch"})
        events = await self.wait_complete(client, sid)
        deltas = [event for event in events if event.type == "message.delta"]
        expected_chunks = (len(config["reply_text"]) + config["chunk_size"] - 1) // config["chunk_size"]
        self.assertEqual(len(deltas), expected_chunks)
        self.assertEqual("".join(event.payload["text"] for event in deltas), config["reply_text"])

        # Overrides are validated and applied; unknown names/fields are 400.
        unknown = await self.set_scenario_http("no-such-scenario")
        self.assertEqual(unknown.status, 400)
        bad_override = await self.set_scenario_http("normal", {"not_a_field": 1})
        self.assertEqual(bad_override.status, 400)
        override = await self.set_scenario_http("normal", {"chunk_delay_ms": 5, "chunk_size": 4})
        self.assertEqual(override.status, 200, override.body)
        self.assertEqual(override.json()["config"]["chunk_delay_ms"], 5)
        self.assertEqual(override.json()["config"]["chunk_size"], 4)

        reset = await http_request(port, "POST", "/__fixture/reset", body={"scenario": "normal"})
        self.assertEqual(reset.status, 200, reset.body)
        after = await http_request(port, "GET", "/__fixture/scenario")
        self.assertEqual(after.json()["name"], "normal")
        self.assertEqual(after.json()["config"]["chunk_delay_ms"], 0)

    async def test_scenario_file_loading(self) -> None:
        original_normal = SCENARIOS["normal"]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "scenarios.json")
            with open(path, "w", encoding="utf-8") as handle:
                json.dump(
                    {
                        "default_scenario": "custom",
                        "scenarios": {
                            "custom": {
                                "reply_text": "自定义场景输出。",
                                "chunk_size": 3,
                                "chunk_delay_ms": 1,
                                "tool_use": True,
                                "approval_mode": "hold",
                            }
                        },
                    },
                    handle,
                )
            try:
                loaded = load_scenario_file(path)
                self.assertEqual(loaded["default"], "custom")
                custom = get_scenario("custom")
                self.assertEqual(custom.reply_text, "自定义场景输出。")
                self.assertEqual(custom.chunk_size, 3)
                self.assertEqual(custom.approval_mode, "hold")

                sim = FixtureGatewaySimulator_for_config("custom")
                await sim.start()
                try:
                    client = await FixtureClient.connect(sim.port, token=TOKEN)
                    try:
                        await client.call("runtime.describe", {})
                        session = await client.call("session.create", {"source": "gui"})
                        await client.call("prompt.submit", {"session_id": session["session_id"], "text": "hi"})
                        requests = await self.wait_for_condition(
                            lambda: [r for r in client.server_requests if r.get("method") == "approval"]
                        )
                        request = requests[-1]
                        self.assertEqual(request["params"]["command"], "rm -rf build")
                        await client.answer_request(request["id"], {"choice": "deny"})
                        events = await self.wait_for_condition(
                            lambda: [
                                e
                                for e in client.events
                                if e.session_id == session["session_id"] and e.type == "message.complete"
                            ]
                        )
                        self.assertIn("拒绝", events[-1].payload["text"])
                    finally:
                        await client.close()
                finally:
                    await sim.stop()

                bad_path = os.path.join(tmp, "bad.json")
                with open(bad_path, "w", encoding="utf-8") as handle:
                    json.dump({"scenarios": {"bad": {"unknown_option": True}}}, handle)
                with self.assertRaises(ValueError):
                    load_scenario_file(bad_path)
                flat_path = os.path.join(tmp, "flat.json")
                with open(flat_path, "w", encoding="utf-8") as handle:
                    json.dump({"chunk_size": 7}, handle)
                loaded_flat = load_scenario_file(flat_path)
                self.assertEqual(loaded_flat["default"], "normal")
                self.assertEqual(get_scenario("normal").chunk_size, 7)
            finally:
                SCENARIOS.pop("custom", None)
                # Restore the built-in normal config mutated by the flat-override part.
                SCENARIOS["normal"] = original_normal

    async def wait_for_condition(self, producer, timeout: float = 5.0):
        deadline = asyncio.get_running_loop().time() + timeout
        while True:
            value = producer()
            if value:
                return value
            if asyncio.get_running_loop().time() > deadline:
                raise AssertionError("timed out waiting for condition")
            await asyncio.sleep(0.01)


def FixtureGatewaySimulator_for_config(scenario: str):
    from hermes_gateway_fixture import GatewaySimulator

    return GatewaySimulator(host="127.0.0.1", port=0, token=TOKEN, scenario=scenario)


class CliSmokeTest(unittest.IsolatedAsyncioTestCase):
    def _free_port(self) -> int:
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            return sock.getsockname()[1]

    async def test_launcher_serve_turn_and_sigterm(self) -> None:
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        launcher = os.path.join(root, "gateway_fixture.py")
        port = self._free_port()
        token = "cli-smoke-token"
        env = dict(os.environ)
        env["HERMES_FIXTURE_TOKEN"] = token
        proc = await asyncio.create_subprocess_exec(
            sys.executable,
            launcher,
            "serve",
            "--port",
            str(port),
            "--scenario",
            "normal",
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=env,
        )
        try:
            line = await asyncio.wait_for(proc.stdout.readline(), timeout=10)
            text = line.decode("utf-8", "replace")
            self.assertIn("listening on http://127.0.0.1:%d" % port, text)
            self.assertIn("scenario=normal", text)
            self.assertIn("auth=required", text)
            self.assertNotIn(token, text)

            health = await http_request(port, "GET", "/api/health", timeout=5)
            self.assertEqual(health.status, 200, health.body)

            client = await FixtureClient.connect(port, token=token)
            try:
                await self.wait_ready(client)
                session = await client.call("session.create", {"source": "gui"})
                sid = session["session_id"]
                await client.call(
                    "prompt.submit", {"session_id": sid, "text": "cli", "submission_id": "cli-1"}
                )
                deadline = asyncio.get_running_loop().time() + 10
                while not any(
                    event.type == "message.complete" and event.session_id == sid for event in client.events
                ):
                    if asyncio.get_running_loop().time() > deadline:
                        raise AssertionError("no message.complete from CLI-launched fixture")
                    await asyncio.sleep(0.01)
                complete = next(
                    event
                    for event in client.events
                    if event.type == "message.complete" and event.session_id == sid
                )
                self.assertEqual(complete.payload["status"], "complete")
            finally:
                await client.close()

            proc.terminate()
            returncode = await asyncio.wait_for(proc.wait(), timeout=10)
            self.assertEqual(returncode, 0)
        finally:
            if proc.returncode is None:
                proc.kill()
                await proc.wait()

        with self.assertRaises(Exception):
            await http_request(port, "GET", "/api/health", timeout=1)

    async def test_cli_metadata_commands(self) -> None:
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        launcher = os.path.join(root, "gateway_fixture.py")
        for args, expected in (
            (["version"], "hermes-gateway-fixture"),
            (["scenarios"], "approval_hold"),
        ):
            proc = await asyncio.create_subprocess_exec(
                sys.executable,
                launcher,
                *args,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE,
            )
            stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=10)
            self.assertEqual(proc.returncode, 0, stderr)
            self.assertIn(expected, stdout.decode())

    async def wait_ready(self, client: FixtureClient) -> None:
        deadline = asyncio.get_running_loop().time() + 5
        while not any(event.type == "gateway.ready" for event in client.events):
            if asyncio.get_running_loop().time() > deadline:
                raise AssertionError("no gateway.ready")
            await asyncio.sleep(0.01)


if __name__ == "__main__":
    unittest.main()
