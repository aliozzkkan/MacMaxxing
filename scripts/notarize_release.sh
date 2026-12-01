#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DMG_PATH="${1:-$ROOT_DIR/dist/MacMaxxing.dmg}"

# Credential preference: keychain profile > App Store Connect API key > Apple ID password.
# The password is only a last resort because notarytool takes it from argv (visible in `ps`).
AUTH_FILE=""
RESULT_PATH=""
cleanup() {
    [[ -n "$AUTH_FILE" ]] && rm -f "$AUTH_FILE"
    [[ -n "$RESULT_PATH" ]] && rm -f "$RESULT_PATH"
    return 0
}
trap cleanup EXIT

NOTARY_AUTH=()
if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
    NOTARY_AUTH=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
elif [[ -n "${NOTARY_API_KEY_P8:-}" && -n "${NOTARY_API_KEY_ID:-}" ]]; then
    # The key is written to a private temp file; only its path appears in argv.
    AUTH_FILE="$(mktemp)"
    chmod 600 "$AUTH_FILE"
    printf '%s\n' "$NOTARY_API_KEY_P8" > "$AUTH_FILE"
    NOTARY_AUTH=(--key "$AUTH_FILE" --key-id "$NOTARY_API_KEY_ID")
    if [[ -n "${NOTARY_API_ISSUER_ID:-}" ]]; then
        NOTARY_AUTH+=(--issuer "$NOTARY_API_ISSUER_ID")
    fi
else
    for var in APPLE_ID APPLE_TEAM_ID APPLE_APP_SPECIFIC_PASSWORD; do
        if [[ -z "${!var:-}" ]]; then
            echo "Missing notarization credentials: set NOTARY_KEYCHAIN_PROFILE, or NOTARY_API_KEY_P8 + NOTARY_API_KEY_ID, or APPLE_ID/APPLE_TEAM_ID/APPLE_APP_SPECIFIC_PASSWORD (missing $var)." >&2
            exit 1
        fi
    done
    echo "Warning: using APPLE_APP_SPECIFIC_PASSWORD on the notarytool command line; prefer NOTARY_KEYCHAIN_PROFILE or an App Store Connect API key." >&2
    NOTARY_AUTH=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
fi

if [[ ! -f "$DMG_PATH" ]]; then
    echo "Missing DMG: $DMG_PATH" >&2
    exit 1
fi

RESULT_PATH="$(mktemp)"

xcrun notarytool submit "$DMG_PATH" \
    "${NOTARY_AUTH[@]}" \
    --wait --output-format json > "$RESULT_PATH"
cat "$RESULT_PATH"

# notarytool may exit successfully even when Apple's verdict is Invalid.
STATUS="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["status"])' "$RESULT_PATH")"
if [[ "$STATUS" != "Accepted" ]]; then
    SUBMISSION_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$RESULT_PATH")"
    xcrun notarytool log "$SUBMISSION_ID" \
        "${NOTARY_AUTH[@]}"
    echo "Apple notarization failed: $STATUS" >&2
    exit 1
fi

# Apple can accept the upload while its ticket-delivery connection drops.
# Retry only stapler's network/service failure; other errors remain fatal.
retry_stapler() {
    local action="$1" attempt staple_status
    for attempt in 1 2 3; do
        if xcrun stapler "$action" "$DMG_PATH"; then
            return 0
        else
            staple_status=$?
            if [[ "$staple_status" -ne 68 || "$attempt" -eq 3 ]]; then
                return "$staple_status"
            fi
            echo "Apple ticket connection failed; retrying $action ($attempt/3)." >&2
            sleep 10
        fi
    done
}
retry_stapler staple
retry_stapler validate

echo "$DMG_PATH"
