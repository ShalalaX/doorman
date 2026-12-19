#!/bin/bash
# Builds the download page into dist/. `ship` runs this before it deploys.
# The app itself is published on GitHub by Scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
rm -rf dist; cp -R public dist
swift Scripts/make-icon.swift "$work/icon.png"
sips -z 256 256 "$work/icon.png" --out dist/icon.png >/dev/null
sed -i '' "s/{{VERSION}}/$(plutil -extract CFBundleShortVersionString raw Info.plist)/g" dist/index.html
! grep -q '{{' dist/index.html || { echo "Unfilled placeholder in dist/index.html" >&2; exit 1; }
