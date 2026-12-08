#!/bin/bash
# Builds "OpenBook LLM.app" for Apple Silicon and runs the core tests.
# Usage: scripts/build.sh            (tests + app)
set -e
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
mkdir -p build
LOG="$ROOT/build/build.log"
: > "$LOG"
FLAGS="-swift-version 5 -O -target arm64-apple-macos14 -file-prefix-map $ROOT=. -debug-prefix-map $ROOT=."
# SwiftUI's @State is a compiler macro in recent SDKs; the macro plugins ship with Xcode, not the Command Line Tools.
if [ -z "$DEVELOPER_DIR" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

echo "== tests $(date)" | tee -a "$LOG"
xcrun swiftc $FLAGS Sources/Core/*.swift Tests/main.swift -o build/openbook-tests >> "$LOG" 2>&1 || { echo "TEST COMPILE FAILED (see build/build.log)"; exit 1; }
./build/openbook-tests "$@" 2>&1 | tee -a "$LOG"

echo "== app $(date)" | tee -a "$LOG"
xcrun swiftc $FLAGS -parse-as-library Sources/Core/*.swift Sources/App/*.swift -o build/OpenBookLLM >> "$LOG" 2>&1 || { echo "APP COMPILE FAILED (see build/build.log)"; exit 1; }

xcrun swiftc -O -target arm64-apple-macos14 tools/icon.swift -o build/render-icon >> "$LOG" 2>&1
./build/render-icon build/icon-1024.png >> "$LOG" 2>&1
rm -rf build/AppIcon.iconset && mkdir build/AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  d=$((s*2)); sips -z $d $d build/icon-1024.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns

APP="build/OpenBook LLM.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/OpenBookLLM "$APP/Contents/MacOS/OpenBookLLM"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >> "$LOG" 2>&1
codesign --verify "$APP" && echo "signature ok" | tee -a "$LOG"
(cd build && rm -f "OpenBook-LLM-macOS-arm64.zip" && ditto -c -k --keepParent "OpenBook LLM.app" "OpenBook-LLM-macOS-arm64.zip")

# Public disk image: the app plus an Applications shortcut to drag it onto.
rm -rf build/dmg-root build/OpenBook-LLM-macOS-arm64.dmg
mkdir -p build/dmg-root
ditto "$APP" "build/dmg-root/OpenBook LLM.app"
ln -s /Applications build/dmg-root/Applications
hdiutil create -volname "OpenBook LLM" -srcfolder build/dmg-root -ov -format UDZO build/OpenBook-LLM-macOS-arm64.dmg >> "$LOG" 2>&1
rm -rf build/dmg-root
echo "disk image ok" | tee -a "$LOG"

# Optional: a Google sign-in ID for your own copy. Kept in Config/google-oauth.local.json (gitignored) and added
# only to the local app, after the public zip above is made, so it never reaches the repository or the release.
if [ -f Config/google-oauth.local.json ]; then
  GID=$(plutil -extract client_id raw -o - Config/google-oauth.local.json)
  GSEC=$(plutil -extract client_secret raw -o - Config/google-oauth.local.json)
  /usr/libexec/PlistBuddy -c "Add :OBGoogleClientID string $GID" -c "Add :OBGoogleClientSecret string $GSEC" "$APP/Contents/Info.plist"
  codesign --force --sign - "$APP" >> "$LOG" 2>&1
  echo "Google sign-in ID added to the local app only" | tee -a "$LOG"
fi
echo "== BUILD OK $(date)" | tee -a "$LOG"
