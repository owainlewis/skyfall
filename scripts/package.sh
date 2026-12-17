#!/bin/bash
set -euo pipefail

# Build the distributable separately so the local app's signature stays intact.
stage=$(mktemp -d .build/package.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Skyfall.app"
exe="Contents/MacOS/Skyfall"
mkdir -p "$app/Contents/MacOS" dist
cp Resources/Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp Sources/Skyfall/Orb.html "$app/Contents/Resources/"
xcrun lipo -create ".build/check/Skyfall.app/$exe" .build/Skyfall-other -output "$app/$exe"
codesign --force --sign - --identifier org.skyfall.widget "$app"
archive=Skyfall-macOS-universal.zip
ditto -c -k --keepParent --norsrc "$app" "$stage/$archive"

# Verify exactly the bytes people will download.
ditto -x -k "$stage/$archive" "$stage/extracted"
extracted="$stage/extracted/Skyfall.app"
codesign --verify --strict --all-architectures "$extracted"
xcrun lipo "$extracted/$exe" -verify_arch arm64 x86_64
plutil -lint "$extracted/Contents/Info.plist"
test -x "$extracted/$exe"
cmp Sources/Skyfall/Orb.html "$extracted/Contents/Resources/Orb.html"
cmp "$app/$exe" "$extracted/$exe"
mv "$stage/$archive" "dist/$archive"
cd dist
shasum -a 256 "$archive" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
