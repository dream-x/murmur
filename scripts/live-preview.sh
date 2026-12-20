#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release -Xswiftc -D -Xswiftc LIVE_PREVIEW
app="dist/Murmur Live.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/skills"
cp .build/release/murmur "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string com.dreamx.murmur.live "$app/Contents/Info.plist"
plutil -replace CFBundleName -string "Murmur Live" "$app/Contents/Info.plist"
cp -R Resources/{en,ru}.lproj "$app/Contents/Resources/"
cp -R skills/murmur-meeting-notes "$app/Contents/Resources/skills/"
codesign --force --sign - --identifier com.dreamx.murmur.live "$app"
ditto -c -k --keepParent "$app" dist/Murmur-Live-0.3.0-arm64.zip
