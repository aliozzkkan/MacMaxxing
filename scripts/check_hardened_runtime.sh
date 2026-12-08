#!/usr/bin/env bash
# Fails when a Developer ID signed app (or REQUIRE_HARDENED_RUNTIME=1) has a
# Mach-O it ships without the hardened runtime. Ad-hoc local builds are skipped.
set -euo pipefail

APP_DIR="${1:?usage: check_hardened_runtime.sh <app>}"
details() { codesign -dvv --verbose=4 "$1" 2>&1 || true; }

main_details="$(details "$APP_DIR")"
if [[ "${REQUIRE_HARDENED_RUNTIME:-}" != "1" ]] && ! grep -q '^Authority=Developer ID Application' <<<"$main_details"; then
    echo "Skipping hardened runtime check: app is not Developer ID signed." >&2
    exit 0
fi

targets=("$APP_DIR/Contents/MacOS/MacMaxxing")
while IFS= read -r path; do targets+=("$path"); done < <(
    find "$APP_DIR/Contents/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) 2>/dev/null
    # Only Mach-O files carry code signature flags; skip helper scripts such as the perl adapter.
    find "$APP_DIR/Contents/Resources/MediaRemoteAdapter" -type f -perm -u+x 2>/dev/null |
        while IFS= read -r candidate; do
            if grep -q 'Mach-O' <<<"$(file -b "$candidate")"; then printf '%s\n' "$candidate"; fi
        done
)
targets+=("$APP_DIR")

failed=0
for target in "${targets[@]}"; do
    if ! grep -Eq 'flags=0x[0-9a-f]+\(.*runtime.*\)' <<<"$(details "$target")"; then
        echo "Hardened runtime missing: $target" >&2
        failed=1
    fi
done
exit "$failed"
