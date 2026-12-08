#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/dist/MacMaxxing.app"
VERIFY_DIR="$(mktemp -d)"
VERIFY_APP="$VERIFY_DIR/MacMaxxing.app"

cleanup() {
    rm -rf "$VERIFY_DIR"
    python3 "$ROOT_DIR/scripts/cleanup_swift_generated_sources.py"
}
trap cleanup EXIT

verify_app_signature() {
    rm -rf "$VERIFY_APP"
    ditto --norsrc --noextattr "$APP_DIR" "$VERIFY_APP"
    codesign --verify --deep --strict "$VERIFY_APP"
}

if [[ ! -f "$ROOT_DIR/Resources/MacMaxxing.icns" ]]; then
    echo "Missing source app icon: Resources/MacMaxxing.icns" >&2
    exit 1
fi

if [[ ! -f "$ROOT_DIR/Resources/MacMaxxingIcon.png" ]]; then
    echo "Missing source app icon preview: Resources/MacMaxxingIcon.png" >&2
    exit 1
fi

python3 - "$ROOT_DIR/Resources/Info.plist" <<'PY'
import plistlib, re, sys
with open(sys.argv[1], 'rb') as source:
    info = plistlib.load(source)
version = info.get('CFBundleShortVersionString', '')
build = info.get('CFBundleVersion', '')
if not isinstance(version, str) or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
    sys.exit('CFBundleShortVersionString must contain three period-separated integers.')
if not isinstance(build, str) or not re.fullmatch(r'[0-9]+(?:\.[0-9]+){0,2}', build):
    sys.exit('CFBundleVersion must contain one to three period-separated integers.')
PY

if [[ "${GITHUB_REF_TYPE:-}" == "tag" ]]; then
    APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
    if [[ "${GITHUB_REF_NAME#v}" != "$APP_VERSION" ]]; then
        echo "Release tag $GITHUB_REF_NAME does not match app version $APP_VERSION" >&2
        exit 1
    fi
fi

# This render check used to be silently skipped by a normal release run.
export MACMAXXING_TELEPROMPTER_QA_PATH="${MACMAXXING_TELEPROMPTER_QA_PATH:-$VERIFY_DIR/teleprompter.png}"
python3 "$ROOT_DIR/scripts/extract_localizations.py" --check
python3 "$ROOT_DIR/scripts/check_localization_coverage.py"
python3 "$ROOT_DIR/scripts/check_localizations.py" --strict
# CI runs the Swift tests in a separate job and sets MACMAXXING_SKIP_SWIFT_TESTS=1.
if [[ "${MACMAXXING_SKIP_SWIFT_TESTS:-0}" != "1" ]]; then
    swift test --package-path "$ROOT_DIR"
fi
"$ROOT_DIR/scripts/build_app.sh"
verify_app_signature
plutil -lint "$APP_DIR/Contents/Info.plist"
bash "$ROOT_DIR/scripts/check_hardened_runtime.sh" "$APP_DIR"
"$ROOT_DIR/scripts/build_dmg.sh"
verify_app_signature

INFO_PLIST="$APP_DIR/Contents/Info.plist"
RESOURCES_DIR="$APP_DIR/Contents/Resources"
FRAMEWORKS_DIR="$APP_DIR/Contents/Frameworks"
ICON_FILE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$INFO_PLIST" 2>/dev/null || true)"

if [[ -z "$ICON_FILE" ]]; then
    echo "Missing CFBundleIconFile in app Info.plist" >&2
    exit 1
fi

if [[ ! -f "$RESOURCES_DIR/$ICON_FILE" ]]; then
    echo "Missing app icon resource: $RESOURCES_DIR/$ICON_FILE" >&2
    exit 1
fi

if [[ ! -f "$FRAMEWORKS_DIR/MediaRemoteAdapter.framework/MediaRemoteAdapter" ]]; then
    echo "Missing MediaRemote Adapter framework" >&2
    exit 1
fi

if [[ ! -f "$FRAMEWORKS_DIR/Sparkle.framework/Sparkle" ]]; then
    echo "Missing Sparkle framework" >&2
    exit 1
fi

if ! grep -q '@rpath/Sparkle.framework' <<<"$(otool -L "$APP_DIR/Contents/MacOS/MacMaxxing")"; then
    echo "MacMaxxing executable is not linked to embedded Sparkle" >&2
    exit 1
fi

for sparkle_key in SUFeedURL SUPublicEDKey SUEnableAutomaticChecks SUVerifyUpdateBeforeExtraction; do
    if ! /usr/libexec/PlistBuddy -c "Print :$sparkle_key" "$INFO_PLIST" >/dev/null 2>&1; then
        echo "Missing Sparkle Info.plist key: $sparkle_key" >&2
        exit 1
    fi
done

if [[ ! -x "$RESOURCES_DIR/MediaRemoteAdapter/mediaremote-adapter.pl" ]]; then
    echo "Missing MediaRemote Adapter script" >&2
    exit 1
fi

if [[ ! -f "$ROOT_DIR/dist/MacMaxxing.dmg" ]]; then
    echo "Missing DMG artifact: dist/MacMaxxing.dmg" >&2
    exit 1
fi

hdiutil imageinfo "$ROOT_DIR/dist/MacMaxxing.dmg" >/dev/null
