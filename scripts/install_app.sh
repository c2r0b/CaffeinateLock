#!/usr/bin/env bash
# Installs build/CaffeinateLock.app into /Applications (or $INSTALL_DIR) and launches it.
#
# Quits a running CaffeinateLock first (wherever it was started from), so the old binary
# isn't left running. Quitting releases an input lock and disconnects a VPN started from the app.
#
# With the default ad-hoc signature every build has a new signature, so the Accessibility and
# Input Monitoring grants of the previous build no longer apply. RESET_PERMISSIONS=1 removes
# those stale entries with tccutil, so System Settings shows a clean list to re-grant from.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CaffeinateLock"
BUNDLE_ID="com.local.caffeinatelock"
SRC="${CAFFEINATELOCK_OUT_DIR:-$ROOT/build}/$APP_NAME.app"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
# Shells such as fish (and make arguments like INSTALL_DIR=~/Applications) can pass "~" through literally.
INSTALL_DIR="${INSTALL_DIR/#\~/$HOME}"
case "$INSTALL_DIR" in
    /*) ;;
    *) echo "error: INSTALL_DIR must be an absolute path (got: $INSTALL_DIR)." >&2; exit 1 ;;
esac
DEST="$INSTALL_DIR/$APP_NAME.app"

if [ ! -d "$SRC" ]; then
    echo "error: $SRC not found. Build it first: make build (or ./scripts/build_app.sh)." >&2
    exit 1
fi

if pgrep -x "$APP_NAME" >/dev/null; then
    echo "Quitting the running $APP_NAME…"
    # A normal quit runs applicationWillTerminate (unlocks input, releases Stay Awake, disconnects the VPN).
    osascript -e "quit app id \"$BUNDLE_ID\"" >/dev/null 2>&1 || true
    for _ in $(seq 1 50); do
        pgrep -x "$APP_NAME" >/dev/null || break
        sleep 0.1
    done
    if pgrep -x "$APP_NAME" >/dev/null; then
        # SIGTERM goes through the same clean shutdown path.
        pkill -TERM -x "$APP_NAME" || true
        sleep 1
    fi
    if pgrep -x "$APP_NAME" >/dev/null; then
        echo "error: $APP_NAME is still running. Quit it from its menu and run this again." >&2
        exit 1
    fi
fi

mkdir -p "$INSTALL_DIR"
rm -rf "$DEST"
ditto "$SRC" "$DEST"
# A locally built app has no quarantine flag, but a copied/downloaded one might, and Gatekeeper would
# then run it from a translocated path (where Launch at Login doesn't work reliably).
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
echo "Installed $DEST"

if [ "${RESET_PERMISSIONS:-0}" = "1" ]; then
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset ListenEvent "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "Removed old Accessibility / Input Monitoring entries for $BUNDLE_ID."
fi

open "$DEST"

cat <<EOF

Next, for Lock Input: in System Settings → Privacy & Security, under BOTH Accessibility and
Input Monitoring, remove any old CaffeinateLock entry (−), add $DEST (+), enable it,
then quit and relaunch CaffeinateLock. (An ad-hoc signed rebuild needs this every time.)
EOF
