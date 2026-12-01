#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$ROOT_DIR/Vendor/mediaremote-adapter"
OUTPUT_ROOT="${1:?Kullanim: build_mediaremote_adapter.sh APP_CONTENTS_DIR}"
FRAMEWORK_DIR="$OUTPUT_ROOT/Frameworks/MediaRemoteAdapter.framework"
VERSION_DIR="$FRAMEWORK_DIR/Versions/A"
RESOURCE_DIR="$OUTPUT_ROOT/Resources/MediaRemoteAdapter"

if [[ ! -f "$SOURCE_DIR/LICENSE" || ! -f "$SOURCE_DIR/bin/mediaremote-adapter.pl" ]]; then
    echo "MediaRemote Adapter kaynaklari eksik: $SOURCE_DIR" >&2
    exit 1
fi

rm -rf "$FRAMEWORK_DIR" "$RESOURCE_DIR"
mkdir -p "$VERSION_DIR/Headers" "$VERSION_DIR/Resources" "$RESOURCE_DIR"

ADAPTER_SOURCES=(
    "$SOURCE_DIR/src/adapter/env.m"
    "$SOURCE_DIR/src/adapter/get.m"
    "$SOURCE_DIR/src/adapter/globals.m"
    "$SOURCE_DIR/src/adapter/keys.m"
    "$SOURCE_DIR/src/adapter/now_playing.m"
    "$SOURCE_DIR/src/adapter/repeat.m"
    "$SOURCE_DIR/src/adapter/seek.m"
    "$SOURCE_DIR/src/adapter/send.m"
    "$SOURCE_DIR/src/adapter/shuffle.m"
    "$SOURCE_DIR/src/adapter/speed.m"
    "$SOURCE_DIR/src/adapter/stream.m"
    "$SOURCE_DIR/src/adapter/test.m"
    "$SOURCE_DIR/src/private/MediaRemote.m"
    "$SOURCE_DIR/src/utility/Debounce.m"
    "$SOURCE_DIR/src/utility/helpers.m"
)

xcrun clang \
    -dynamiclib \
    -fobjc-arc \
    -fvisibility=default \
    -arch arm64 \
    -arch x86_64 \
    -mmacosx-version-min=14.0 \
    -I "$SOURCE_DIR/include" \
    -I "$SOURCE_DIR/src" \
    "${ADAPTER_SOURCES[@]}" \
    -framework Foundation \
    -framework AppKit \
    -framework UniformTypeIdentifiers \
    -Wl,-install_name,@rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter \
    -o "$VERSION_DIR/MediaRemoteAdapter"

cp "$SOURCE_DIR/include/MediaRemoteAdapter.h" "$VERSION_DIR/Headers/MediaRemoteAdapter.h"
cp "$SOURCE_DIR/Info.plist" "$VERSION_DIR/Resources/Info.plist"
ln -s A "$FRAMEWORK_DIR/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$FRAMEWORK_DIR/MediaRemoteAdapter"
ln -s Versions/Current/Headers "$FRAMEWORK_DIR/Headers"
ln -s Versions/Current/Resources "$FRAMEWORK_DIR/Resources"

xcrun clang \
    -fobjc-arc \
    -arch arm64 \
    -arch x86_64 \
    -mmacosx-version-min=14.0 \
    "$SOURCE_DIR/src/test/main.m" \
    "$SOURCE_DIR/src/test/NowPlayingTest.m" \
    -I "$SOURCE_DIR/src/test" \
    -framework Foundation \
    -framework MediaPlayer \
    -o "$RESOURCE_DIR/MediaRemoteAdapterTestClient"

cp "$SOURCE_DIR/bin/mediaremote-adapter.pl" "$RESOURCE_DIR/mediaremote-adapter.pl"
cp "$SOURCE_DIR/LICENSE" "$RESOURCE_DIR/LICENSE"
chmod +x "$RESOURCE_DIR/mediaremote-adapter.pl" "$RESOURCE_DIR/MediaRemoteAdapterTestClient"

xattr -cr "$FRAMEWORK_DIR" "$RESOURCE_DIR" 2>/dev/null || true
codesign --force --deep --sign - "$FRAMEWORK_DIR" >/dev/null
codesign --force --sign - "$RESOURCE_DIR/MediaRemoteAdapterTestClient" >/dev/null
