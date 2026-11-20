#!/bin/zsh
# Builds RestStop.app into ./build. Needs Xcode (or its command line tools). Run: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
APP=build/RestStop.app
rm -rf "$APP" build/obj
mkdir -p "$APP/Contents/MacOS" build/obj
cp Info.plist "$APP/Contents/Info.plist"

# Build once for Apple silicon and once for Intel, then join them so one app runs on both.
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos14.2" Sources/*.swift -o "build/obj/RestStop-$arch"
done
lipo -create build/obj/RestStop-arm64 build/obj/RestStop-x86_64 -output "$APP/Contents/MacOS/RestStop"

# Draw the app icon from the same code that draws the cartoon eyes, then package it.
mkdir -p "$APP/Contents/Resources" build/AppIcon.iconset
"$APP/Contents/MacOS/RestStop" --render-icon build/icon.png
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon.png --out build/AppIcon.iconset/icon_${size}x${size}.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon.png --out build/AppIcon.iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
