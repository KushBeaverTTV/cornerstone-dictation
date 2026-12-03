#!/bin/bash
# Builds dist/Cornerstone Dictation.app and a .dmg for both Apple and Intel chips. Run on a Mac with Xcode: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --arch arm64 --arch x86_64
APP="dist/Cornerstone Dictation.app"
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/apple/Products/Release/CornerstoneDictation "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
swift icon.swift dist/icon.png
mkdir dist/AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s dist/icon.png --out dist/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) dist/icon.png --out dist/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns dist/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf dist/AppIcon.iconset
# Signed for this machine only: there is no Apple developer certificate.
codesign --force --deep --sign - "$APP"
mkdir dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applications
hdiutil create -volname "Cornerstone Dictation" -srcfolder dist/dmg -ov -format UDZO dist/CornerstoneDictation-1.0.0.dmg >/dev/null
rm -rf dist/dmg
shasum -a 256 dist/CornerstoneDictation-1.0.0.dmg
