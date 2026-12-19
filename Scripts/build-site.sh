#!/bin/bash
# Builds Doorman.app and the download page into dist/. `ship` runs this before it deploys.
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh
rm -rf dist; cp -R public dist
ditto -c -k --norsrc --noextattr --noqtn --keepParent Doorman.app dist/Doorman.zip
sips -s format png -z 256 256 Doorman.app/Contents/Resources/Doorman.icns --out dist/icon.png >/dev/null
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
hash=$(shasum -a 256 dist/Doorman.zip | cut -d' ' -f1)
size="$(( ($(stat -f %z dist/Doorman.zip) + 1023) / 1024 )) KB"
sed -i '' -e "s/{{VERSION}}/$version/g" -e "s/{{SHA256}}/$hash/g" -e "s/{{SIZE}}/$size/g" dist/index.html
! grep -q '{{' dist/index.html || { echo "Unfilled placeholder in dist/index.html" >&2; exit 1; }
echo "Doorman $version, $size, $hash"
