#!/usr/bin/env bash
set -euo pipefail

# Data Protection Keychain scopes the vault key to this signed application.
APP_PATH="$1"
SIGN_IDENTITY="$2"
TEAM_ID="$(codesign -dv "$APP_PATH" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [[ -z "$TEAM_ID" || "$TEAM_ID" == "not set" ]]; then
    echo "Güvenli Raf için Apple kod imzası gerekli; bu imzasız derlemede kasa kullanılamaz." >&2
    exit 0
fi
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP_PATH/Contents/Info.plist")"
# With the Network Guard extension embedded the app needs the profile that also carries the
# system-extension and network-extension entitlements, not just any profile for the bundle id.
NETWORK_GUARD_EMBEDDED=0
if [[ -d "$APP_PATH/Contents/Library/SystemExtensions/com.local.MacMaxxing.NetworkGuard.systemextension" ]]; then
    NETWORK_GUARD_EMBEDDED=1
fi
find_profile() {
if [[ "$NETWORK_GUARD_EMBEDDED" == "1" ]]; then
    python3 "$(dirname "${BASH_SOURCE[0]}")/find_network_guard_profile.py" app "$TEAM_ID" "$SIGN_IDENTITY" \
        || { echo 'Ağ denetimi için geçerli uygulama profili bulunamadı. NETWORK_GUARD_APP_PROFILE yolunu ayarlayın.' >&2; return 1; }
    return
fi
python3 - "$TEAM_ID" "$BUNDLE_ID" "$SIGN_IDENTITY" <<'PY'
import datetime, os, pathlib, plistlib, ssl, subprocess, sys
team, bundle, identity = sys.argv[1:]
certificate = subprocess.run(['security', 'find-certificate', '-c', identity, '-p'], capture_output=True, text=True)
if certificate.returncode: sys.exit('İmzalama sertifikası okunamadı.')
certificate_bytes = ssl.PEM_cert_to_DER_cert(certificate.stdout)
override = os.environ.get('SECURE_SHELF_PROVISIONING_PROFILE')
roots = [pathlib.Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles',
         pathlib.Path.home() / 'Library/MobileDevice/Provisioning Profiles']
paths = [pathlib.Path(override)] if override else [p for root in roots if root.exists() for p in root.iterdir()]
matches = []
for path in paths:
    result = subprocess.run(['security', 'cms', '-D', '-i', str(path)], capture_output=True)
    if result.returncode: continue
    try: profile = plistlib.loads(result.stdout)
    except Exception: continue
    entitlements = profile.get('Entitlements', {})
    app = entitlements.get('com.apple.application-identifier', '')
    if 'OSX' not in profile.get('Platform', []): continue
    if app not in (team + '.' + bundle, team + '.*'): continue
    if profile.get('ExpirationDate', datetime.datetime.min) <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None): continue
    if certificate_bytes not in profile.get('DeveloperCertificates', []): continue
    matches.append((profile['ExpirationDate'], str(path)))
if not matches:
    sys.exit('Güvenli Raf için geçerli Mac imzalama profili bulunamadı. SECURE_SHELF_PROVISIONING_PROFILE yolunu ayarlayın.')
print(max(matches)[1])
PY
}
if ! PROFILE_PATH="$(find_profile)"; then
    if [[ "${SECURE_SHELF_PROFILE_OPTIONAL:-0}" == "1" ]]; then
        echo "Güvenli Raf için Mac imzalama profili yok; debug uygulaması derlenecek, korumalı kasa erişimi kullanılamayacak." >&2
        exit 0
    fi
    exit 1
fi
cp "$PROFILE_PATH" "$APP_PATH/Contents/embedded.provisionprofile"
NETWORK_GUARD_ENTITLEMENTS=""
if [[ "$NETWORK_GUARD_EMBEDDED" == "1" ]]; then
    NETWORK_GUARD_ENTITLEMENTS="<key>com.apple.developer.system-extension.install</key><true/>
<key>com.apple.developer.networking.networkextension</key><array>
<string>content-filter-provider-systemextension</string>
<string>app-proxy-provider-systemextension</string>
</array>
<key>com.apple.security.application-groups</key><array><string>$TEAM_ID.$BUNDLE_ID</string></array>"
fi
# Hardened runtime (Developer ID builds) silently denies these resources unless the signature
# declares them: no system prompt appears and the request just fails. Each one matches a usage
# description in Info.plist (calendars also covers reminders).
RESOURCE_ACCESS_ENTITLEMENTS="<key>com.apple.security.personal-information.calendars</key><true/>
<key>com.apple.security.personal-information.location</key><true/>
<key>com.apple.security.device.camera</key><true/>
<key>com.apple.security.device.audio-input</key><true/>
<key>com.apple.security.automation.apple-events</key><true/>"
ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$ENTITLEMENTS"' EXIT
cat > "$ENTITLEMENTS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.application-identifier</key><string>$TEAM_ID.$BUNDLE_ID</string>
<key>com.apple.developer.team-identifier</key><string>$TEAM_ID</string>
<key>keychain-access-groups</key><array><string>$TEAM_ID.$BUNDLE_ID</string></array>
$RESOURCE_ACCESS_ENTITLEMENTS
$NETWORK_GUARD_ENTITLEMENTS
</dict></plist>
EOF
# shellcheck disable=SC2054 # the commas belong to one codesign option value
ARGS=(--force --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS" --preserve-metadata=identifier,requirements,flags,runtime)
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then ARGS+=(--timestamp); fi
codesign "${ARGS[@]}" "$APP_PATH"
