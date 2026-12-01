#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
export DEVELOPER_DIR

APP_PATH="$ROOT_DIR/dist/MacMaxxing.app"
HELPER_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$HELPER_DIR"
    python3 "$ROOT_DIR/scripts/cleanup_swift_generated_sources.py"
}
trap cleanup EXIT
xcrun swiftc "$ROOT_DIR/scripts/relaunch_debug_app.swift" -o "$HELPER_DIR/relaunch"

# Close cleanly before the build replaces the bundle of a running process.
# Cancellation or a slow save stops this script; never force user work closed.
"$HELPER_DIR/relaunch" quit com.local.MacMaxxing 60

"$ROOT_DIR/scripts/build_debug_app.sh"
"$HELPER_DIR/relaunch" start "$APP_PATH" 60
