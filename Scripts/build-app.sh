#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bundle="$PWD/dist/MonicalPicTool.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Resources/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
binary="$bundle/Contents/MacOS/MonicalPicTool"
new_binary=$(mktemp "$bundle/Contents/MacOS/.build.XXXXXX")
trap 'rm -f "$new_binary"' EXIT
cp "$(swift build -c release --show-bin-path)/MonicalPicTool" "$new_binary"
chmod 755 "$new_binary"
mv -f "$new_binary" "$binary"
cp Scripts/Info.plist "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - --identifier app.monical.pictool "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
echo "$bundle"
