#!/usr/bin/env bash
# Builds a release binary and wraps it in CaffeinateLock.app.
#
# macOS ties Accessibility / Input Monitoring grants to the app's bundle identifier
# and code signature, so the bundle id in Resources/Info.plist must stay stable.
# Set CODESIGN_IDENTITY (e.g. "Apple Development: Your Name (TEAMID)") to sign with a real
# certificate; grants then survive rebuilds. With the default ad-hoc signature ("-"),
# macOS may ask you to re-grant permissions after each rebuild.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CaffeinateLock"
OUT_DIR="${CAFFEINATELOCK_OUT_DIR:-$ROOT/build}"
APP="$OUT_DIR/$APP_NAME.app"
IDENTITY="${CODESIGN_IDENTITY:--}"

cd "$ROOT"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

codesign --force --sign "$IDENTITY" --identifier com.local.caffeinatelock "$APP"

echo "Built $APP"
