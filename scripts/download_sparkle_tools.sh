#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPARKLE_VERSION="2.9.6"
SPARKLE_ARCHIVE_SHA256="52bf9e88cdd972fc0c81501377a880e90d47031bd8ca5462488f843e2609e192"
TOOLS_DIR="$ROOT_DIR/.build/sparkle-tools/$SPARKLE_VERSION"
GENERATE_APPCAST="$TOOLS_DIR/bin/generate_appcast"

if [[ -x "$GENERATE_APPCAST" ]]; then
    echo "$TOOLS_DIR"
    exit 0
fi

TEMP_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$TEMP_DIR"
}
trap cleanup EXIT

ARCHIVE_PATH="$TEMP_DIR/Sparkle.tar.xz"
curl --fail --location --silent --show-error \
    "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz" \
    --output "$ARCHIVE_PATH"

ACTUAL_SHA256="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
if [[ "$ACTUAL_SHA256" != "$SPARKLE_ARCHIVE_SHA256" ]]; then
    echo "Sparkle araç paketi doğrulanamadı" >&2
    exit 1
fi

mkdir -p "$TOOLS_DIR"
tar -xJf "$ARCHIVE_PATH" -C "$TOOLS_DIR"
echo "$TOOLS_DIR"
