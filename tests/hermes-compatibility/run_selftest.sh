#!/usr/bin/env bash
# Run the fixture selftest.
#
#   1. unittest suite (in-process simulator on ephemeral ports, stdlib only)
#   2. start_fixture.sh / stop_fixture.sh smoke on a non-default loopback port (19511)
#   3. one real WS turn through the reference client against the background process
#
# No network access, no production Hermes instance (19419) is touched, no credential is printed.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Deterministic fixture-only token for the smoke test; never printed.
export HERMES_FIXTURE_TOKEN="${HERMES_FIXTURE_TOKEN:-selftest-fixture-token}"

echo "== unittest: tests/test_*.py =="
python3 -m unittest discover -s tests -p 'test_*.py' -v

SMOKE_PORT="${FIXTURE_SMOKE_PORT:-19511}"
export FIXTURE_STATE_DIR="$SCRIPT_DIR/.run/selftest"
export FIXTURE_PORT="$SMOKE_PORT"
export FIXTURE_SCENARIO="${FIXTURE_SMOKE_SCENARIO:-canonical_normal}"
mkdir -p "$FIXTURE_STATE_DIR"

cleanup() {
  bash "$SCRIPT_DIR/stop_fixture.sh" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "== smoke: start_fixture.sh on 127.0.0.1:$SMOKE_PORT =="
bash "$SCRIPT_DIR/start_fixture.sh"

python3 - "$SMOKE_PORT" <<'PY'
import asyncio
import os
import sys

sys.path.insert(0, os.getcwd())
from hermes_gateway_fixture import FixtureClient, http_request


async def main() -> None:
    port = int(sys.argv[1])
    token = os.environ.get("HERMES_FIXTURE_TOKEN") or "fixture-token"
    health = await http_request(port, "GET", "/api/health")
    assert health.status == 200 and health.json()["ok"] is True, health.body
    client = await FixtureClient.connect(port, token=token)
    try:
        ready = await client.wait_event(type="gateway.ready", timeout=5)
        assert ready.payload["session_authority"] is True, ready.payload
        session = await client.call("session.create", {"source": "gui", "title": "smoke"})
        sid = session["session_id"]
        await client.call("prompt.submit", {"session_id": sid, "text": "smoke", "submission_id": "smoke-1"})
        events = await client.wait_event_seq("message.complete", sid, timeout=10)
        assert events[-1].payload["status"] == "complete", events[-1].payload
        assert events[-1].payload["text"], events[-1].payload
    finally:
        await client.close()


asyncio.run(main())
print("WS smoke OK: gateway.ready -> session.create -> prompt.submit -> message.complete")
PY

echo "== smoke: stop_fixture.sh =="
bash "$SCRIPT_DIR/stop_fixture.sh"
python3 - "$SMOKE_PORT" <<'PY'
import sys
import urllib.error
import urllib.request

port = int(sys.argv[1])
try:
    urllib.request.urlopen("http://127.0.0.1:%d/api/health" % port, timeout=0.5)
except (urllib.error.URLError, ConnectionError, OSError):
    print("fixture stopped: health endpoint unreachable")
else:
    raise SystemExit("fixture still answering after stop_fixture.sh")
PY
echo "ALL SELFTESTS PASSED"
