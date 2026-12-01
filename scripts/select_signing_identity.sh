#!/usr/bin/env bash
set -euo pipefail

# Explicit release configuration takes precedence. Otherwise preserve the
# identity of an installed copy so debug/release rebuilds share privacy grants.
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
    printf '%s\n' "$DEVELOPER_ID_APPLICATION"
    exit 0
fi

available_identities="$(security find-identity -v -p codesigning 2>/dev/null)"
for existing_app in "/Applications/MacMaxxing.app" "${1:-}"; do
    [[ -n "$existing_app" && -d "$existing_app" ]] || continue
    authority="$(codesign -dvv "$existing_app" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)"
    if [[ -n "$authority" ]] && printf '%s\n' "$available_identities" | grep -Fq "\"$authority\""; then
        printf '%s\n' "$authority"
        exit 0
    fi
done
identity="$(printf '%s\n' "$available_identities" | sed -n 's/.*"\(Apple Development:.*\)"/\1/p' | head -n 1)"
printf '%s\n' "${identity:--}"
