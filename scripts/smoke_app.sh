#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if pgrep -x MacMaxxing >/dev/null 2>&1; then
  echo "MacMaxxing zaten çalışıyor; çalışan uygulama kapatılmadı."
  exit 2
fi
trap 'python3 scripts/cleanup_swift_generated_sources.py' EXIT
swift build --package-path .

LOG_FILE="${TMPDIR:-/tmp}/macmaxxing-smoke.log"
.build/debug/MacMaxxing >"$LOG_FILE" 2>&1 &
APP_PID=$!

sleep "${SMOKE_SECONDS:-3}"

if kill -0 "$APP_PID" 2>/dev/null; then
  echo "MacMaxxing running: $APP_PID"
  kill "$APP_PID" 2>/dev/null || true
  wait "$APP_PID" 2>/dev/null || true
  exit 0
fi

echo "MacMaxxing exited early"
cat "$LOG_FILE"
exit 1
