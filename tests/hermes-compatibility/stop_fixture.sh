#!/usr/bin/env bash
# Stop the background Hermes gateway fixture started by start_fixture.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${FIXTURE_STATE_DIR:-$SCRIPT_DIR/.run}"
PID_FILE="$STATE_DIR/fixture.pid"
URL_FILE="$STATE_DIR/fixture.url"

if [[ ! -f "$PID_FILE" ]]; then
  echo "fixture not running (no pid file)"
  exit 0
fi

PID="$(cat "$PID_FILE" 2>/dev/null || true)"
if [[ -z "$PID" ]] || ! kill -0 "$PID" 2>/dev/null; then
  echo "fixture not running (stale pid file removed)"
  rm -f "$PID_FILE" "$URL_FILE"
  exit 0
fi

kill -TERM "$PID" 2>/dev/null || true
for _ in $(seq 1 50); do
  if ! kill -0 "$PID" 2>/dev/null; then
    break
  fi
  sleep 0.1
done
if kill -0 "$PID" 2>/dev/null; then
  kill -KILL "$PID" 2>/dev/null || true
  sleep 0.2
fi
rm -f "$PID_FILE" "$URL_FILE"
echo "fixture stopped pid=$PID"
