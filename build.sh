#!/bin/bash
# Builds DeVig TV.app (Mac). Uses VLC.app's libvlc for hardware decoding of each tile.
set -e
cd "$(dirname "$0")"
VLC=/Applications/VLC.app/Contents/MacOS
APP="build/DeVig TV.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target ${ARCH:-x86_64}-apple-macos13 \
  -import-objc-header src/bridge.h -Xcc -I"$VLC/include" \
  -L"$VLC/lib" -lvlc -Xlinker -rpath -Xlinker "$VLC/lib" \
  src/*.swift -o "$APP/Contents/MacOS/DeVigTV"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force -s - "$APP" >/dev/null
echo "built $APP"
