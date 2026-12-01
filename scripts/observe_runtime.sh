#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

DURATION_SECONDS="${OBSERVE_SECONDS:-60}"
SAMPLE_SECONDS="${OBSERVE_SAMPLE_SECONDS:-5}"
LOG_FILE="${TMPDIR:-/tmp}/macmaxxing-runtime-observe.log"

if pgrep -x MacMaxxing >/dev/null 2>&1; then
  echo "MacMaxxing zaten çalışıyor; çalışan uygulama kapatılmadı."
  exit 2
fi
APP_PID=""
cleanup() {
  if [[ -n "$APP_PID" ]]; then
    kill "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
  fi
  python3 scripts/cleanup_swift_generated_sources.py
}
trap cleanup EXIT
swift build --package-path .

.build/debug/MacMaxxing >"$LOG_FILE" 2>&1 &
APP_PID=$!

echo "pid,cpu_percent,rss_kb"
END_TIME=$((SECONDS + DURATION_SECONDS))
while [ "$SECONDS" -lt "$END_TIME" ]; do
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    echo "MacMaxxing exited early"
    cat "$LOG_FILE"
    exit 1
  fi

  ps -p "$APP_PID" -o pid=,%cpu=,rss= | awk '{$1=$1; print $1 "," $2 "," $3}'
  sleep "$SAMPLE_SECONDS"
done
