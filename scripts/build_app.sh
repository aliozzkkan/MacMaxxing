#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/MacMaxxing.app"
BUILD_DIR="$(mktemp -d)"
PREPARED_DIR=""
PREVIOUS_APP=""
INSTALL_COMPLETED=0
BUILD_APP_DIR="$BUILD_DIR/MacMaxxing.app"
CONTENTS_DIR="$BUILD_APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"

cleanup() {
    rm -rf "$BUILD_DIR"
    if [[ "$INSTALL_COMPLETED" == "0" && -n "$PREVIOUS_APP" && -d "$PREVIOUS_APP" ]]; then
        rm -rf "$APP_DIR"
        if ! mv "$PREVIOUS_APP" "$APP_DIR"; then
            echo "Önceki uygulama geri taşınamadı; korunmuş kopya: $PREVIOUS_APP" >&2
            return
        fi
    fi
    if [[ -n "$PREPARED_DIR" ]]; then rm -rf "$PREPARED_DIR"; fi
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
    xattr -dr com.apple.macl "$target" 2>/dev/null || true
    xattr -dr com.apple.provenance "$target" 2>/dev/null || true
}

remove_duplicate_app_artifacts() {
    mkdir -p "$DIST_DIR"
    find "$DIST_DIR" -maxdepth 1 -name 'MacMaxxing*.app' -type d ! -path "$APP_DIR" -prune -exec rm -rf {} +
}

swift build -c release --package-path "$ROOT_DIR"

BIN_DIR="$(swift build -c release --package-path "$ROOT_DIR" --show-bin-path)"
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
SIGN_IDENTITY="$(bash "$ROOT_DIR/scripts/select_signing_identity.sh" "$APP_DIR")"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "Uyarı: Kod imzalama sertifikası bulunamadı; izinler yeniden derlemeden sonra sıfırlanabilir." >&2
else
    echo "Kod imzası: $SIGN_IDENTITY" >&2
fi
SIGNING_ARGS=(--force --deep --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
    SIGNING_ARGS+=(--options runtime --timestamp)
fi
# --deep does not discover standalone executables in Contents/Resources.
# Sign the adapter helper before sealing the containing app bundle.
codesign "${SIGNING_ARGS[@]}" "$RESOURCES_DIR/MediaRemoteAdapter/MediaRemoteAdapterTestClient" >/dev/null
codesign "${SIGNING_ARGS[@]}" "$BUILD_APP_DIR" >/dev/null
# Network Guard: embeds and signs the system extension when the Apple profiles exist, after the
# --deep signature above (which would otherwise replace its entitlements) and before the final app signing.
bash "$ROOT_DIR/scripts/embed_network_guard.sh" "$BUILD_APP_DIR" "$SIGN_IDENTITY" "$BIN_DIR"
clean_app_metadata "$BUILD_APP_DIR"
bash "$ROOT_DIR/scripts/sign_secure_shelf.sh" "$BUILD_APP_DIR" "$SIGN_IDENTITY"
clean_app_metadata "$BUILD_APP_DIR"
codesign --verify --deep --strict "$BUILD_APP_DIR"

# Verify the copy on the actual destination volume before moving the old app.
mkdir -p "$DIST_DIR"
PREPARED_DIR="$(mktemp -d "$DIST_DIR/.MacMaxxing-release-XXXXXX")"
PREPARED_APP="$PREPARED_DIR/MacMaxxing.app"
ditto --norsrc --noextattr "$BUILD_APP_DIR" "$PREPARED_APP"
clean_app_metadata "$PREPARED_APP"
codesign --verify --deep --strict "$PREPARED_APP"
PREVIOUS_APP="$PREPARED_DIR/previous.app"
if [[ -d "$APP_DIR" ]]; then mv "$APP_DIR" "$PREVIOUS_APP"; fi
mv "$PREPARED_APP" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
INSTALL_COMPLETED=1
remove_duplicate_app_artifacts

"$ROOT_DIR/scripts/deduplicate_app_copies.sh" "$APP_DIR"

echo "$APP_DIR"
