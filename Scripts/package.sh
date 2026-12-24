#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release --product JSONViewer
binary="$(swift build -c release --show-bin-path)/JSONViewer"
app="dist/JSON Viewer.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp "$binary" "$app/Contents/MacOS/JSONViewer"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" dist/JSONViewer.zip
du -sh "$app"
