#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Kullanim: $0 /tam/yol/MacMaxxing.app" >&2
    exit 64
fi

KEEP_APP="$1"
BUNDLE_ID="com.local.MacMaxxing"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ ! -d "$KEEP_APP" ]]; then
    echo "Korunacak uygulama bulunamadi: $KEEP_APP" >&2
    exit 66
fi

KEEP_BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw "$KEEP_APP/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$KEEP_BUNDLE_ID" != "$BUNDLE_ID" ]]; then
    echo "Beklenmeyen bundle kimligi: $KEEP_BUNDLE_ID" >&2
    exit 65
fi

normalize_path() {
    local path="$1"
    if [[ -e "$path" ]]; then
        (cd "$(dirname "$path")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$path")")
    else
        printf '%s\n' "${path#/private}"
    fi
}

KEEP_NORMALIZED="$(normalize_path "$KEEP_APP")"

# Launch Services silinmis test klasorlerini de bir sure hatirlayabilir.
# Bu nedenle once ayni bundle kimligine ait eski kayitlari dusuruyoruz.
while IFS= read -r registered_app; do
    [[ -n "$registered_app" ]] || continue
    if [[ "$(normalize_path "$registered_app")" != "$KEEP_NORMALIZED" ]]; then
        "$LSREGISTER" -u "$registered_app" >/dev/null 2>&1 || true
    fi
done < <(
    "$LSREGISTER" -dump 2>/dev/null | awk '
        /^-+$/ { app_path = ""; next }
        /^path:[[:space:]]+/ {
            app_path = $0
            sub(/^path:[[:space:]]+/, "", app_path)
            next
        }
        /^identifier:[[:space:]]+(com\.local\.MacMaxxing[^[:space:]]*|com\.audit\.MacMaxxing)$/ && app_path != "" {
            sub(/[[:space:]]+\(0x[0-9a-fA-F]+\)$/, "", app_path)
            print app_path
        }
    '
)

remove_duplicate_apps_below() {
    local search_root="$1"
    [[ -d "$search_root" ]] || return 0

    while IFS= read -r candidate; do
        [[ "$(normalize_path "$candidate")" != "$KEEP_NORMALIZED" ]] || continue

        local candidate_bundle_id
        candidate_bundle_id="$(plutil -extract CFBundleIdentifier raw "$candidate/Contents/Info.plist" 2>/dev/null || true)"
        if [[ "$candidate_bundle_id" != "$BUNDLE_ID" \
            && "$candidate_bundle_id" != "$BUNDLE_ID".* \
            && "$candidate_bundle_id" != com.local.MacMaxxingMediaQA* \
            && "$candidate_bundle_id" != "com.audit.MacMaxxing" ]]; then
            continue
        fi

        "$LSREGISTER" -u "$candidate" >/dev/null 2>&1 || true
        rm -rf -- "$candidate"
        echo "Eski uygulama kopyasi kaldirildi: $candidate" >&2
    done < <(find "$search_root" -maxdepth 4 -type d -name 'MacMaxxing*.app' -prune 2>/dev/null)
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
remove_duplicate_apps_below "$ROOT_DIR/dist"
remove_duplicate_apps_below "$ROOT_DIR/.qa"
remove_duplicate_apps_below "${TMPDIR%/}"
remove_duplicate_apps_below "/private/tmp"

# Tek kalan, guncel uygulamayi yeniden kaydet.
"$LSREGISTER" -f "$KEEP_APP" >/dev/null 2>&1

# Launch Services taramasi bazi disklerde imzayi bozan Finder ek verileri
# birakabiliyor. Uygulama icerigine dokunmadan bu ek verileri temizle.
dot_clean -m "$KEEP_APP" 2>/dev/null || true
xattr -cr "$KEEP_APP" 2>/dev/null || true
xattr -dr com.apple.FinderInfo "$KEEP_APP" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$KEEP_APP" 2>/dev/null || true
xattr -dr 'com.apple.fileprovider.fpfs#P' "$KEEP_APP" 2>/dev/null || true
xattr -dr com.apple.macl "$KEEP_APP" 2>/dev/null || true
xattr -dr com.apple.provenance "$KEEP_APP" 2>/dev/null || true
