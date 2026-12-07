#!/bin/bash
#
# Build a Release version of Screen Recorder and install it to /Applications.
# The app is signed with a stable, self-signed identity ("Screen Recorder
# Local") so macOS PERSISTS Screen Recording / Microphone permissions across
# launches and rebuilds (ad-hoc signing does not persist them).
#
# Run once to set up, and again whenever you want to update the installed copy:
#   ./Tools/install.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="ScreenRecorder"
IDENTITY="Screen Recorder Local"
BUILT_APP="build/Build/Products/Release/${APP_NAME}.app"
DEST="/Applications/${APP_NAME}.app"

# 1. Ensure the stable signing identity exists.
if ! security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
    echo "▸ Signing identity '$IDENTITY' not found — creating it…"
    ./Tools/create-signing-cert.sh
fi

# 2. Build Release (the project is configured to sign with the identity above).
echo "▸ Building Release…"
xcodebuild -scheme "$APP_NAME" -configuration Release -derivedDataPath build clean build \
    | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true

if [ ! -d "$BUILT_APP" ]; then
    echo "✗ Build failed — $BUILT_APP not found." >&2
    exit 1
fi

# 3. Replace the installed copy.
echo "▸ Quitting any running copy…"
osascript -e "tell application \"$APP_NAME\" to quit" >/dev/null 2>&1 || true
killall "$APP_NAME" 2>/dev/null || true
sleep 1

echo "▸ Installing to $DEST…"
rm -rf "$DEST"
cp -R "$BUILT_APP" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

echo "✓ Installed $DEST"
codesign -dvv "$DEST" 2>&1 | grep -E "Authority|Signature=" || true
echo "▸ Launching…"
open "$DEST"
