#!/bin/bash
# Builds Doorman.app next to this script. Set SIGN_IDENTITY to sign with your own certificate.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
app="$work/Doorman.app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/Doorman.iconset"
cp Info.plist "$app/Contents/Info.plist"

swiftc -O -swift-version 6 -default-isolation MainActor -target "$(uname -m)-apple-macosx27.0" \
  Sources/*.swift -o "$app/Contents/MacOS/Doorman" & compile=$!
swift Scripts/make-icon.swift "$work/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$work/icon.png" --out "$work/Doorman.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$work/icon.png" --out "$work/Doorman.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$work/Doorman.iconset" -o "$app/Contents/Resources/Doorman.icns"
wait $compile

codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
rm -rf Doorman.app; mv "$app" Doorman.app
echo "Built Doorman.app"
