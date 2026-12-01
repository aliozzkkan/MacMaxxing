#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/MacMaxxing.app"
BUILD_DIR="$(mktemp -d)"
BUILD_APP_DIR="$BUILD_DIR/MacMaxxing.app"
CONTENTS_DIR="$BUILD_APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"

cleanup() {
    rm -rf "$BUILD_DIR"
    python3 "$ROOT_DIR/scripts/cleanup_swift_generated_sources.py"
}
trap cleanup EXIT

clean_app_metadata() {
    local target="$1"
    dot_clean -m "$target" 2>/dev/null || true
    xattr -cr "$target" 2>/dev/null || true
    xattr -dr com.apple.FinderInfo "$target" 2>/dev/null || true
    xattr -dr com.apple.ResourceFork "$target" 2>/dev/null || true
    xattr -dr 'com.apple.fileprovider.fpfs#P' "$target" 2>/dev/null || true
}

# SwiftPM'in mevcut debug onbellegini korur ve yalnizca degisen kodu derler.
swift build -c debug --package-path "$ROOT_DIR"
BIN_DIR="$(swift build -c debug --package-path "$ROOT_DIR" --show-bin-path)"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$FRAMEWORKS_DIR"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/MacMaxxing.icns" "$RESOURCES_DIR/MacMaxxing.icns"
# Preserve project and third-party notices in distributed application bundles.
cp "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/LICENSE"
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$RESOURCES_DIR/THIRD_PARTY_NOTICES.md"
mkdir -p "$RESOURCES_DIR/docs/licenses" "$RESOURCES_DIR/Resources/AIProviderIcons"
cp "$ROOT_DIR/docs/licenses/"*.txt "$RESOURCES_DIR/docs/licenses/"
cp "$ROOT_DIR/Resources/AIProviderIcons/SOURCES.md" "$RESOURCES_DIR/Resources/AIProviderIcons/SOURCES.md"
cp "$ROOT_DIR/docs/OPENUSAGE_INTEGRATION.md" "$RESOURCES_DIR/docs/OPENUSAGE_INTEGRATION.md"
cp -R "$ROOT_DIR/Resources/AIProviderIcons" "$RESOURCES_DIR/AIProviderIcons"
# Bundled widget packages and the packages migration installs for existing layouts
# (each skipped while its folder only holds .gitkeep).
for WIDGET_FOLDER in BundledWidgets MigrationWidgets; do
    if [ -n "$(find "$ROOT_DIR/Resources/$WIDGET_FOLDER" -type f ! -name '.gitkeep' -print -quit)" ]; then
        ditto --norsrc --noextattr "$ROOT_DIR/Resources/$WIDGET_FOLDER" "$RESOURCES_DIR/$WIDGET_FOLDER"
        rm -f "$RESOURCES_DIR/$WIDGET_FOLDER/.gitkeep"
    fi
done
cp "$BIN_DIR/MacMaxxing" "$MACOS_DIR/MacMaxxing"
"$ROOT_DIR/scripts/copy_localization_resources.sh" "$BIN_DIR" "$RESOURCES_DIR"
ditto --norsrc --noextattr "$BIN_DIR/Sparkle.framework" "$FRAMEWORKS_DIR/Sparkle.framework"
"$ROOT_DIR/scripts/build_mediaremote_adapter.sh" "$CONTENTS_DIR"
chmod +x "$MACOS_DIR/MacMaxxing"
clean_app_metadata "$BUILD_APP_DIR"

# Reuse the same identity selection as release packaging to preserve privacy grants.
SIGN_IDENTITY="$(bash "$ROOT_DIR/scripts/select_signing_identity.sh" "$APP_DIR")"
SIGNING_ARGS=(--force --deep --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
    SIGNING_ARGS+=(--options runtime --timestamp)
fi
# The standalone resource helper is not discovered by --deep.
codesign "${SIGNING_ARGS[@]}" "$RESOURCES_DIR/MediaRemoteAdapter/MediaRemoteAdapterTestClient" >/dev/null
codesign "${SIGNING_ARGS[@]}" "$BUILD_APP_DIR" >/dev/null
# Network Guard: embeds and signs the system extension when the Apple profiles exist.
bash "$ROOT_DIR/scripts/embed_network_guard.sh" "$BUILD_APP_DIR" "$SIGN_IDENTITY" "$BIN_DIR"
# A Mac provisioning profile is needed only by Secure Shelf. A debug build
# without one must still run; the protected keychain continues to fail closed.
SECURE_SHELF_PROFILE_OPTIONAL=1 bash "$ROOT_DIR/scripts/sign_secure_shelf.sh" "$BUILD_APP_DIR" "$SIGN_IDENTITY"

mkdir -p "$DIST_DIR"
rm -rf "$APP_DIR"
ditto --norsrc --noextattr "$BUILD_APP_DIR" "$APP_DIR"
clean_app_metadata "$APP_DIR"
# The bundle was already signed in the temporary directory. Signing again
# under Documents can race with File Provider adding Finder metadata and fail
# even though the copied signature itself is valid.
codesign --verify --deep "$APP_DIR"

"$ROOT_DIR/scripts/deduplicate_app_copies.sh" "$APP_DIR"

echo "$APP_DIR"
