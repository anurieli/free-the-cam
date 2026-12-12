#!/bin/bash
# Build Free the Cam.app and install it to ~/Applications.
# SIGN_IDENTITY defaults to ad-hoc (-). macOS asks for camera and mic again after each ad-hoc rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="dist/Free the Cam.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Recorder .build/release/free-the-cam-mcp "$APP/Contents/MacOS/"
cp scripts/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" Resources/Icon/AppIcon.iconset
# The sheet with the laptop, the mug and the bookshelf every room is made with.
cp -R Resources/Room "$APP/Contents/Resources/Room"
codesign --force --deep -s "${SIGN_IDENTITY:--}" "$APP"
if pgrep -f "$HOME/Applications/(Free the Cam|Recorder).app/Contents/MacOS/Recorder" >/dev/null; then
  echo "Free the Cam is open. Quit it first, then run this again. (Built in $APP)" >&2
  exit 1
fi
DEST="${INSTALL_DIR:-$HOME/Applications}/Free the Cam.app"
mkdir -p "$(dirname "$DEST")"
rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "Installed $DEST"
