#!/usr/bin/env bash
# Builds the Sparkle update site (versioned DMG + signed appcast.xml) for macmaxxing.appnor.io/sparkle.
# The EdDSA private key lives in this Mac's login keychain under the account "MacMaxxing"
# (created with `generate_keys --account MacMaxxing`); its public half is SUPublicEDKey in Info.plist.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DMG_PATH="${1:-$ROOT_DIR/dist/MacMaxxing.dmg}"
SITE_DIR="${2:-$ROOT_DIR/dist/update-site}"
FEED_ROOT="https://macmaxxing.appnor.io/sparkle"
KEY_ACCOUNT="${SPARKLE_KEY_ACCOUNT:-MacMaxxing}"

if [[ ! -f "$DMG_PATH" ]]; then
    echo "Missing DMG: $DMG_PATH" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
TOOLS_DIR="$("$ROOT_DIR/scripts/download_sparkle_tools.sh")"
GENERATE_APPCAST="$TOOLS_DIR/bin/generate_appcast"

rm -rf "$SITE_DIR"
mkdir -p "$SITE_DIR"
# A versioned file name keeps CDN and browser caches from serving an older DMG under a new signature.
ditto --norsrc --noextattr "$DMG_PATH" "$SITE_DIR/MacMaxxing-$VERSION.dmg"
# Same base name as the DMG: generate_appcast embeds it as this update's release notes.
RELEASE_NOTES="$ROOT_DIR/docs/releases/$VERSION.md"
[[ -f "$RELEASE_NOTES" ]] && cp "$RELEASE_NOTES" "$SITE_DIR/MacMaxxing-$VERSION.md"

APPCAST_ARGS=(
    --download-url-prefix "$FEED_ROOT/"
    --link "https://macmaxxing.appnor.io"
    --maximum-versions 3
    --embed-release-notes
    "$SITE_DIR"
)

if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    printf '%s' "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST" --ed-key-file - "${APPCAST_ARGS[@]}"
else
    "$GENERATE_APPCAST" --account "$KEY_ACCOUNT" "${APPCAST_ARGS[@]}"
fi

if [[ ! -s "$SITE_DIR/appcast.xml" ]]; then
    echo "Sparkle appcast üretilemedi" >&2
    exit 1
fi

echo "$SITE_DIR/appcast.xml"
