#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/dist/MacMaxxing.app"
DMG_DIR="$ROOT_DIR/dist/dmg"
DMG_PATH="$ROOT_DIR/dist/MacMaxxing.dmg"
VOLUME_NAME="MacMaxxing"

if [[ ! -d "$APP_DIR" ]]; then
    "$ROOT_DIR/scripts/build_app.sh" >/dev/null
fi

xattr -cr "$APP_DIR"

rm -rf "$DMG_DIR" "$DMG_PATH"
mkdir -p "$DMG_DIR"

ditto --norsrc --noextattr "$APP_DIR" "$DMG_DIR/MacMaxxing.app"
ln -s /Applications "$DMG_DIR/Applications"

hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$DMG_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

rm -rf "$DMG_DIR"
xattr -cr "$APP_DIR"

if [[ "${DEVELOPER_ID_APPLICATION:-}" == Developer\ ID\ Application:* ]]; then
    codesign --force --sign "$DEVELOPER_ID_APPLICATION" --timestamp "$DMG_PATH"
    codesign --verify --strict "$DMG_PATH"
fi

echo "$DMG_PATH"
