#!/bin/bash
# Builds Slate.app (Mac; was DeVig TV). Video is Apple's AVFoundation (hardware decode, native on Apple Silicon): no VLC or other installs.
set -e
cd "$(dirname "$0")"
APP="build/Slate.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for A in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $A-apple-macos13 src/*.swift -o "build/Slate-$A"
done
lipo -create build/Slate-arm64 build/Slate-x86_64 -output "$APP/Contents/MacOS/Slate"
rm -f build/Slate-arm64 build/Slate-x86_64
cp Info.plist "$APP/Contents/Info.plist"
cp assets/Slate.icns "$APP/Contents/Resources/Slate.icns"
# Signed with a local certificate (signing/, made once on this Mac) so the signature stays the same across
# rebuilds: the Keychain and macOS permissions keep trusting Slate instead of asking again after every build.
KC="$PWD/signing/slate.keychain-db"
if [ -f "$KC" ]; then
  security unlock-keychain -p "$(cat signing/.pw)" "$KC"
  codesign --force --keychain "$KC" -s "Slate Local Signing" --entitlements signing/Slate.entitlements "$APP" >/dev/null
else
  codesign --force -s - "$APP" >/dev/null
fi
echo "built $APP"

# keep the copy in Applications current (Spotlight, Launchpad, Dock)
ditto "$APP" /Applications/Slate.app
