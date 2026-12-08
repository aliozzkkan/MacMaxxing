#!/usr/bin/env bash
set -euo pipefail

# Usage: embed_network_guard.sh <app-path> <sign-identity> <bin-dir>
# Embeds and signs the Network Guard system extension in the app bundle. Without the Apple
# provisioning profiles it needs, it prints a warning and embeds nothing (exit 0), so the app
# builds in monitoring-only mode.
APP_PATH="$1"
SIGN_IDENTITY="$2"
BIN_DIR="$3"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXTENSION_ID="com.local.MacMaxxing.NetworkGuard"

skip() {
    echo "Ağ denetimi motoru için $1 bulunamadı; uygulama izleme moduyla derlendi." >&2
    echo "Ayrıntılar: docs/NETWORK_GUARD.md" >&2
    exit 0
}

if [[ "$SIGN_IDENTITY" == "-" ]]; then skip "Apple kod imzası ve profiller"; fi
if [[ ! -x "$BIN_DIR/MacMaxxingNetworkGuard" ]]; then skip "MacMaxxingNetworkGuard çalıştırılabilir dosyası"; fi

TEAM_ID="$(codesign -dv "$APP_PATH" 2>&1 | sed -n 's/^TeamIdentifier=//p' || true)"
if [[ -z "$TEAM_ID" || "$TEAM_ID" == "not set" ]]; then skip "takım kimliği"; fi

# The app profile only has to exist here; the app bundle itself is signed by the caller.
if ! python3 "$ROOT_DIR/scripts/find_network_guard_profile.py" app "$TEAM_ID" "$SIGN_IDENTITY" >/dev/null; then
    skip "uygulama (system extension + ağ uzantısı) profili"
fi
if ! EXTENSION_PROFILE="$(python3 "$ROOT_DIR/scripts/find_network_guard_profile.py" extension "$TEAM_ID" "$SIGN_IDENTITY")"; then
    skip "ağ uzantısı profili"
fi

APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
APP_BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP_PATH/Contents/Info.plist")"

EXTENSION_DIR="$APP_PATH/Contents/Library/SystemExtensions/$EXTENSION_ID.systemextension"
rm -rf "$EXTENSION_DIR"
mkdir -p "$EXTENSION_DIR/Contents/MacOS"
cp "$BIN_DIR/MacMaxxingNetworkGuard" "$EXTENSION_DIR/Contents/MacOS/$EXTENSION_ID"
chmod +x "$EXTENSION_DIR/Contents/MacOS/$EXTENSION_ID"
cp "$EXTENSION_PROFILE" "$EXTENSION_DIR/Contents/embedded.provisionprofile"
sed -e "s|__TEAM_ID__|$TEAM_ID|g" -e "s|__VERSION__|$APP_VERSION|g" -e "s|__BUILD__|$APP_BUILD|g" \
    "$ROOT_DIR/Resources/NetworkGuard/Info.plist" > "$EXTENSION_DIR/Contents/Info.plist"
plutil -lint "$EXTENSION_DIR/Contents/Info.plist" >/dev/null

ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$ENTITLEMENTS"' EXIT
cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.application-identifier</key><string>$TEAM_ID.$EXTENSION_ID</string>
<key>com.apple.developer.team-identifier</key><string>$TEAM_ID</string>
<key>com.apple.developer.networking.networkextension</key><array>
<string>content-filter-provider-systemextension</string>
<string>app-proxy-provider-systemextension</string>
</array>
<key>com.apple.security.application-groups</key><array><string>$TEAM_ID.com.local.MacMaxxing</string></array>
</dict></plist>
PLIST
ARGS=(--force --sign "$SIGN_IDENTITY" --options runtime --entitlements "$ENTITLEMENTS")
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then ARGS+=(--timestamp); fi
codesign "${ARGS[@]}" "$EXTENSION_DIR" >/dev/null
echo "Ağ denetimi motoru gömüldü: $EXTENSION_ID" >&2
