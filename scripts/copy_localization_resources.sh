#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $# -ne 2 ]]; then
    echo "Kullanım: $0 <SwiftPM derleme dizini> <uygulama Contents/Resources dizini>" >&2
    exit 1
fi

BIN_DIR="$1"
RESOURCES_DIR="$2"
BUNDLE_NAME="MacMaxxing_MacMaxxingCore.bundle"
SOURCE_BUNDLE="$BIN_DIR/$BUNDLE_NAME"

if [[ ! -d "$SOURCE_BUNDLE" ]]; then
    echo "Yerelleştirme kaynak paketi bulunamadı: $SOURCE_BUNDLE" >&2
    exit 1
fi

mkdir -p "$RESOURCES_DIR"
ditto --norsrc --noextattr "$SOURCE_BUNDLE" "$RESOURCES_DIR/$BUNDLE_NAME"

# System permission prompts read InfoPlist.strings from the application bundle.
# Copy every locale here so adding a language requires no packaging changes.
shopt -s nullglob
LOCALE_DIRS=("$ROOT_DIR/Resources/Localizations/"*.lproj)
if [[ ${#LOCALE_DIRS[@]} -eq 0 ]]; then
    echo "Uygulama yerelleştirme kaynakları bulunamadı." >&2
    exit 1
fi
for LOCALE_DIR in "${LOCALE_DIRS[@]}"; do
    ditto --norsrc --noextattr "$LOCALE_DIR" "$RESOURCES_DIR/$(basename "$LOCALE_DIR")"
done
