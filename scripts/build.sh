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
echo "== BUILD OK $(date)" | tee -a "$LOG"
