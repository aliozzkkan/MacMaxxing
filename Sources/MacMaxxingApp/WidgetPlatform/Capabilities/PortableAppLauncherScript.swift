import Foundation

/// The launcher placed inside every portable app folder as `<Name> Portable.app/Contents/MacOS/launcher`.
///
/// It is a plain bash script so the folder keeps working on any Mac, with or without MacMaxxing.
/// Verified behaviour (see `docs/superpowers/specs/2026-11-16-portable-apps-widget-design.md`):
/// - `CFFIXED_USER_HOME` + `HOME` redirect every standard-API path (Application Support, Caches,
///   Saved State, …) into `Data/Home`; plain `HOME` alone is ignored by Cocoa apps.
/// - `cfprefsd` ignores the redirect, so settings are swapped with `defaults export/import` and this
///   Mac's own copy is parked in `~/Library/Caches/io.appnor.portable/<bundle id>` for the session.
/// - Entries the app still writes into the real `~/Library` under its own name are learned into
///   `.portable/sync.list`, kept in `Data/Sync` and brought in for later sessions.
/// - An interrupted session (power loss, unplugged disk) is repaired by the next launch of any copy.
enum PortableAppLauncherScript {
    static let source = #"""
#!/bin/bash
# MacMaxxing portable launcher.
#
# Runs the app in App/ with its user data kept in Data/, then leaves this Mac as it found it:
# - The app's home is redirected into Data/Home (CFFIXED_USER_HOME + HOME), which covers
#   Application Support, Caches, Saved State and everything else found through the standard APIs.
# - Settings go through cfprefsd, which ignores the redirect: this Mac's own copy is parked in
#   ~/Library/Caches/io.appnor.portable for the session, the portable copy is loaded and later saved
#   back into Data/Preferences.
# - Anything the app still writes into the real ~/Library under its own name is learned, kept in
#   Data/Sync and brought in for later sessions.
# A session that is cut off (power loss, unplugged disk) is repaired by the next launch of any copy.
set -u
LAUNCHER_APP="$(cd "$(dirname "$0")/../.." && pwd -P)"
ROOT="$(dirname "$LAUNCHER_APP")"
META="$ROOT/.portable"
CONF="$META/portable.conf"

alert() {
    /usr/bin/osascript -e 'on run argv' -e 'display alert (item 1 of argv) message (item 2 of argv) as critical' \
        -e 'end run' "$1" "$2" >/dev/null 2>&1
}

[ -f "$CONF" ] || { alert "Portable" "portable.conf is missing."; exit 1; }
# shellcheck disable=SC1090
. "$CONF"

APP="$ROOT/$APP_PATH"
DATA="$ROOT/Data"
PHOME="$DATA/Home"
PREFS="$DATA/Preferences"
SYNCDIR="$DATA/Sync"
SYNC_LIST="$META/sync.list"
LIB="$HOME/Library"
STATE="$LIB/Caches/io.appnor.portable"
RECOVERY="$STATE/$BUNDLE_ID"
OWNED="$RECOVERY/owned.list"
LOCK="$META/running.lock"
STAMP="portable-backup"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$META/launcher.log" 2>/dev/null; }

[ -x "$APP/Contents/MacOS/$EXECUTABLE" ] || { alert "$APP_NAME" "$MSG_MISSING"; exit 1; }
mkdir -p "$PHOME" "$PREFS" "$SYNCDIR" "$STATE" 2>/dev/null && touch "$SYNC_LIST" 2>/dev/null \
    || { alert "$APP_NAME" "$MSG_READONLY"; exit 1; }

# One session per folder: a second double-click brings the running app forward.
if ! mkdir "$LOCK" 2>/dev/null; then
    OLD_PID="$(cat "$LOCK/pid" 2>/dev/null || true)"
    if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
        /usr/bin/osascript -e "tell application id \"$BUNDLE_ID\" to activate" >/dev/null 2>&1
        exit 0
    fi
    rm -rf "$LOCK"; mkdir "$LOCK" || exit 1
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT

# The same app already running from anywhere else would share (and clobber) its settings.
if [ -n "$(/usr/bin/lsappinfo find bundleid="$BUNDLE_ID" 2>/dev/null)" ]; then
    alert "$APP_NAME" "$MSG_ALREADY_RUNNING"
    exit 1
fi

pref_export() { /usr/bin/defaults export "$1" "$2" >/dev/null 2>&1; }
pref_import() { [ -f "$2" ] && /usr/bin/defaults import "$1" "$2" >/dev/null 2>&1; }
pref_clear() {
    /usr/bin/defaults delete "$1" >/dev/null 2>&1
    rm -f "$LIB/Preferences/$1.plist"
}

# Takes one session path out of ~/Library into `$2` (a Data/Sync folder) and puts this Mac's parked
# copy back. The old portable copy is replaced only after the new one has arrived. Returns 1 when the
# path could not be moved; the parked copy then stays parked for the next launch to retry.
take_out() {
    local rel="$1" dest="$2"
    if [ -e "$LIB/$rel" ]; then
        mkdir -p "$(dirname "$dest/$rel")" 2>/dev/null
        rm -rf "$dest/$rel.incoming"
        mv "$LIB/$rel" "$dest/$rel.incoming" 2>/dev/null || return 1
        rm -rf "$dest/$rel"
        mv "$dest/$rel.incoming" "$dest/$rel"
    fi
    if [ -e "$LIB/$rel.$STAMP" ]; then mv "$LIB/$rel.$STAMP" "$LIB/$rel"; fi
    return 0
}

# Puts back everything a session in `RECOVERY` left behind. `$1` is where its portable data goes;
# when that folder is not here (the disk is unplugged) the data is kept in STATE/orphans instead.
restore_host() {
    local dest="$1" rel pending=""
    if [ -f "$OWNED" ]; then
        while IFS= read -r rel; do
            [ -n "$rel" ] || continue
            take_out "$rel" "$dest" || { pending="$pending$rel"$'\n'; log "could not take $rel back"; }
        done < "$OWNED"
    fi
    if [ -n "$pending" ]; then printf '%s' "$pending" > "$OWNED"; else rm -f "$OWNED"; fi
    pref_clear "$BUNDLE_ID"
    pref_import "$BUNDLE_ID" "$RECOVERY/prefs.plist"
    rm -f "$RECOVERY/prefs.plist" "$RECOVERY/root"
    [ -n "$pending" ] || rm -rf "$RECOVERY"
    rmdir "$STATE" 2>/dev/null
    return 0
}

# A session that was cut off left this Mac's settings and paths parked: repair that first.
if [ -d "$RECOVERY" ]; then
    log "repairing an interrupted session"
    OWNER="$(cat "$RECOVERY/root" 2>/dev/null || true)"
    if [ -n "$OWNER" ] && [ -d "$OWNER/Data/Preferences" ]; then
        DEST="$OWNER/Data/Sync"
        pref_export "$BUNDLE_ID" "$OWNER/Data/Preferences/$BUNDLE_ID.plist"
    else
        DEST="$STATE/orphans/$BUNDLE_ID"
    fi
    restore_host "$DEST"
    if [ -d "$RECOVERY" ]; then alert "$APP_NAME" "$MSG_RECOVERY_FAILED"; exit 1; fi
fi

mkdir -p "$RECOVERY" && echo "$ROOT" > "$RECOVERY/root" && : > "$OWNED" \
    || { alert "$APP_NAME" "$MSG_READONLY"; exit 1; }

# 1. Settings: park this Mac's own copy, load the portable one.
pref_export "$BUNDLE_ID" "$RECOVERY/prefs.plist"
pref_clear "$BUNDLE_ID"
pref_import "$BUNDLE_ID" "$PREFS/$BUNDLE_ID.plist"

# Names in ~/Library that carry this app's identity (bundle id, name or executable), matched on
# the last path component without .plist/.savedState, in one awk pass.
KEYS="$BUNDLE_ID|$APP_NAME|$EXECUTABLE"
belonging() {
    /usr/bin/awk -v keys="$KEYS" 'BEGIN { n = split(tolower(keys), k, "|") }
        { name = tolower($0); sub(/.*\//, "", name); sub(/\.plist$/, "", name); sub(/\.savedstate$/, "", name)
          for (i = 1; i <= n; i++) if (k[i] != "" && (name == k[i] || index(name, k[i] ".") == 1)) { print; break } }'
}
# Second level of ~/Library. Preferences go through cfprefsd above; containers belong to macOS.
snapshot() {
    (cd "$LIB" && /usr/bin/find . -mindepth 2 -maxdepth 2 2>/dev/null | sed 's|^\./||' \
        | grep -v -e '^Preferences/' -e '^Containers/' -e '^Group Containers/' -e '^Caches/io\.appnor\.portable$' \
            -e "\.$STAMP\$" | sort)
}

# 2. Paths learned in earlier sessions come in. This Mac's own copy is parked next to itself; when
#    macOS refuses (protected app data) the path is skipped for this session.
while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if [ -e "$LIB/$rel" ] && ! mv "$LIB/$rel" "$LIB/$rel.$STAMP" 2>/dev/null; then
        log "skip $rel (this Mac's copy is protected)"; continue
    fi
    echo "$rel" >> "$OWNED"
    if [ -e "$SYNCDIR/$rel" ]; then
        mkdir -p "$(dirname "$LIB/$rel")"
        mv "$SYNCDIR/$rel" "$LIB/$rel" 2>/dev/null || log "could not bring $rel in"
    fi
done < "$SYNC_LIST"

# 3. Run. Apps that relaunch themselves (updates, restarts) keep running past the first process.
BEFORE="$(snapshot)"
/usr/bin/xattr -dr com.apple.quarantine "$APP" >/dev/null 2>&1
log "start $APP_NAME"
CFFIXED_USER_HOME="$PHOME" HOME="$PHOME" "$APP/Contents/MacOS/$EXECUTABLE" "$@" >/dev/null 2>&1
while /usr/bin/pgrep -f "$APP/Contents/MacOS/" >/dev/null 2>&1; do sleep 2; done
log "stop $APP_NAME"

# 4. New entries that carry the app's identity are portable data from now on. Entries that existed
#    before the session are never taken: they are this Mac's or another app's.
AFTER="$(snapshot)"
while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    grep -qxF "$rel" "$OWNED" && continue
    grep -qxF "$rel" "$SYNC_LIST" || echo "$rel" >> "$SYNC_LIST"
    echo "$rel" >> "$OWNED"
    log "learned $rel"
done <<< "$(comm -13 <(echo "$BEFORE") <(echo "$AFTER") | belonging)"

# 5. Settings and session paths go back into Data/, this Mac's own copies come back.
rm -f "$PREFS/$BUNDLE_ID.plist"
pref_export "$BUNDLE_ID" "$PREFS/$BUNDLE_ID.plist"
restore_host "$SYNCDIR"
log "clean"
exit 0
"""#
}
