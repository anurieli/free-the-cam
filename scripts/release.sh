#!/bin/bash
# Build dist/Free-the-Cam-<version>.zip, to download. Publishes nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT
# The last flags keep this Mac's folder names out of the app.
swift build -c release --scratch-path "$BUILD/b" -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xswiftc -gnone
APP="$BUILD/Free the Cam.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
cp "$BUILD/b/release/Recorder" "$APP/Contents/MacOS/Recorder"
cp "$BUILD/b/release/free-the-cam-mcp" "$APP/Contents/MacOS/free-the-cam-mcp"
strip -S -x "$APP/Contents/MacOS/"*
cp scripts/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" Resources/Icon/AppIcon.iconset
cp LICENSE "$APP/Contents/Resources/"
mkdir "$APP/Contents/Resources/Licenses"
cp -R "$BUILD/b/checkouts/FluidAudio/LICENSE" "$BUILD/b/checkouts/FluidAudio/ThirdPartyLicenses" "$APP/Contents/Resources/Licenses/"
codesign --force --deep -s "${SIGN_IDENTITY:--}" "$APP"
if cat "$APP/Contents/MacOS/"* | strings - | grep -F "$HOME"; then echo "The app has this Mac's folder names in it." >&2; exit 1; fi
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" scripts/Info.plist)
ZIP="dist/Free-the-Cam-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
echo "$ZIP"
