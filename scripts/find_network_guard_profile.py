#!/usr/bin/env python3
"""Finds a macOS provisioning profile that can carry Network Guard entitlements.

Usage: find_network_guard_profile.py <app|extension> <team-id> <sign-identity>
Prints the newest matching profile path; exits 1 (nothing printed) when there is none.
Overrides: NETWORK_GUARD_APP_PROFILE, NETWORK_GUARD_EXTENSION_PROFILE.
"""
import datetime, os, pathlib, plistlib, ssl, subprocess, sys

kind, team, identity = sys.argv[1:4]
bundle = 'com.local.MacMaxxing' if kind == 'app' else 'com.local.MacMaxxing.NetworkGuard'
override = os.environ.get('NETWORK_GUARD_APP_PROFILE' if kind == 'app' else 'NETWORK_GUARD_EXTENSION_PROFILE')
required_ne = {'content-filter-provider-systemextension', 'app-proxy-provider-systemextension'}

certificate = subprocess.run(['security', 'find-certificate', '-c', identity, '-p'], capture_output=True, text=True)
if certificate.returncode:
    sys.exit(1)
certificate_bytes = ssl.PEM_cert_to_DER_cert(certificate.stdout)
roots = [pathlib.Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles',
         pathlib.Path.home() / 'Library/MobileDevice/Provisioning Profiles']
paths = [pathlib.Path(override)] if override else [p for root in roots if root.exists() for p in root.iterdir()]
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
matches = []
for path in paths:
    result = subprocess.run(['security', 'cms', '-D', '-i', str(path)], capture_output=True)
    if result.returncode:
        continue
    try:
        profile = plistlib.loads(result.stdout)
    except Exception:
        continue
    entitlements = profile.get('Entitlements', {})
    if 'OSX' not in profile.get('Platform', []):
        continue
    if entitlements.get('com.apple.application-identifier', '') != team + '.' + bundle:
        continue
    if profile.get('ExpirationDate', datetime.datetime.min) <= now:
        continue
    if certificate_bytes not in profile.get('DeveloperCertificates', []):
        continue
    if not required_ne.issubset(set(entitlements.get('com.apple.developer.networking.networkextension', []))):
        continue
    if kind == 'app' and not entitlements.get('com.apple.developer.system-extension.install'):
        continue
    matches.append((profile['ExpirationDate'], str(path)))
if not matches:
    sys.exit(1)
print(max(matches)[1])
