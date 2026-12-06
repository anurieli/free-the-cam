#!/bin/bash
# Build Recorder.app and install it to ~/Applications.
# SIGN_IDENTITY defaults to ad-hoc (-). macOS asks for camera and mic again after each ad-hoc rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=dist/Recorder.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Recorder "$APP/Contents/MacOS/Recorder"
cp scripts/Info.plist "$APP/Contents/Info.plist"
codesign --force --deep -s "${SIGN_IDENTITY:--}" "$APP"
if pgrep -f "$HOME/Applications/Recorder.app/Contents/MacOS/Recorder" >/dev/null; then
  echo "Recorder is open. Quit it first, then run this again. (Built in $APP)" >&2
  exit 1
fi
DEST="${INSTALL_DIR:-$HOME/Applications}/Recorder.app"
mkdir -p "$(dirname "$DEST")"
rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "Installed $DEST"
