#!/usr/bin/env bash
# Start the Hermes gateway fixture as a background process.
#
# Environment:
#   FIXTURE_HOST          bind address (default 127.0.0.1)
#   FIXTURE_PORT          bind port (default 19501; deliberately avoids 19419)
#   FIXTURE_SCENARIO      scenario name (default normal); also accepted as $1
#   FIXTURE_SCENARIO_FILE optional JSON scenario definitions
#   FIXTURE_STATE_DIR     pid/log directory (default tests/hermes-compatibility/.run)
#   FIXTURE_TOKEN_FILE    file holding the fixture token (never printed); alternatively
#                         export HERMES_FIXTURE_TOKEN in the environment
#   FIXTURE_NO_AUTH=1     disable auth (debug only)
#   FIXTURE_NO_CONTROL=1  disable /__fixture/* control endpoints
#
# The fixture token is never passed on the command line (only the file path or env var name).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOST="${FIXTURE_HOST:-127.0.0.1}"
PORT="${FIXTURE_PORT:-19501}"
SCENARIO="${1:-${FIXTURE_SCENARIO:-normal}}"
STATE_DIR="${FIXTURE_STATE_DIR:-$SCRIPT_DIR/.run}"
mkdir -p "$STATE_DIR"

PID_FILE="$STATE_DIR/fixture.pid"
LOG_FILE="$STATE_DIR/fixture.log"
URL_FILE="$STATE_DIR/fixture.url"

if [[ -f "$PID_FILE" ]]; then
  EXISTING_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -n "$EXISTING_PID" ]] && kill -0 "$EXISTING_PID" 2>/dev/null; then
    echo "fixture already running (pid=$EXISTING_PID, url=http://$HOST:$PORT/api/ws)"
    exit 0
  fi
  rm -f "$PID_FILE"
fi

ARGS=(serve --host "$HOST" --port "$PORT" --scenario "$SCENARIO")
if [[ -n "${FIXTURE_SCENARIO_FILE:-}" ]]; then
  ARGS+=(--scenario-file "$FIXTURE_SCENARIO_FILE")
fi
if [[ -n "${FIXTURE_TOKEN_FILE:-}" ]]; then
  ARGS+=(--token-file "$FIXTURE_TOKEN_FILE")
fi
if [[ "${FIXTURE_NO_AUTH:-0}" == "1" ]]; then
  ARGS+=(--no-auth)
fi
if [[ "${FIXTURE_NO_CONTROL:-0}" == "1" ]]; then
  ARGS+=(--no-control)
fi

nohup python3 "$SCRIPT_DIR/gateway_fixture.py" "${ARGS[@]}" >"$LOG_FILE" 2>&1 &
PID=$!
echo "$PID" >"$PID_FILE"

for _ in $(seq 1 60); do
  if ! kill -0 "$PID" 2>/dev/null; then
    echo "fixture failed to start; last log lines:" >&2
    tail -n 20 "$LOG_FILE" >&2 || true
    rm -f "$PID_FILE"
    exit 1
  fi
  if python3 - "$HOST" "$PORT" <<'PY' >/dev/null 2>&1
import sys
import urllib.request

host, port = sys.argv[1], int(sys.argv[2])
with urllib.request.urlopen("http://%s:%d/api/health" % (host, port), timeout=0.5) as response:
    if response.status != 200:
        raise SystemExit(1)
PY
  then
    printf 'http://%s:%d\n' "$HOST" "$PORT" >"$URL_FILE"
    echo "fixture started pid=$PID url=http://$HOST:$PORT/api/ws scenario=$SCENARIO"
    exit 0
  fi
  sleep 0.2
done

echo "timed out waiting for fixture on $HOST:$PORT; last log lines:" >&2
tail -n 20 "$LOG_FILE" >&2 || true
kill "$PID" 2>/dev/null || true
rm -f "$PID_FILE"
exit 1
