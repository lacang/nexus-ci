#!/usr/bin/env bash
# 天枢 Nexus 原型启动脚本（独立目录、独立端口、独立状态）
set -euo pipefail
cd "$(dirname "$0")"
PY="${NEXUS_PYTHON:-/opt/hermes/.venv/bin/python}"
HOST="${NEXUS_HOST:-0.0.0.0}"
PORT="${NEXUS_PORT:-3095}"
LOG="${NEXUS_LOG:-/opt/data/nexus/prototype/.state/nexus.log}"
PIDFILE="${NEXUS_PIDFILE:-/opt/data/nexus/prototype/.state/nexus.pid}"
ENVFILE="${NEXUS_TTS_ENV_FILE:-/opt/data/nexus/prototype/.state/tts.env}"
mkdir -p /opt/data/nexus/prototype/.state
if [ -f "$ENVFILE" ]; then
  set -a
  . "$ENVFILE"
  set +a
fi
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "nexus already running pid=$(cat "$PIDFILE")"
  exit 0
fi
setsid nohup "$PY" -m uvicorn server:app --host "$HOST" --port "$PORT" --proxy-headers --forwarded-allow-ips='*' >>"$LOG" 2>&1 &
echo $! > "$PIDFILE"
for i in $(seq 1 30); do
  if curl -fsS -m 2 "http://127.0.0.1:$PORT/healthz" >/dev/null 2>&1; then
    echo "nexus started pid=$(cat "$PIDFILE") port=$PORT"
    exit 0
  fi
  sleep 0.3
done
echo "nexus failed to start; see $LOG" >&2
tail -30 "$LOG" >&2 || true
exit 1
