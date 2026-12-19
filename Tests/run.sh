#!/bin/bash
# Builds harmless sample apps in a temporary folder and checks the approval logic against them.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d); trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
s="$work/samples"; mkdir -p "$s/folder"
mark() { xattr -w com.apple.quarantine "0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$1"; }

base="$work/Base.app"; mkdir -p "$base/Contents/MacOS" "$base/Contents/Resources"
plutil -create xml1 "$base/Contents/Info.plist"
for pair in CFBundleExecutable=Base CFBundleIdentifier=test.doorman.sample CFBundlePackageType=APPL; do
  plutil -insert "${pair%%=*}" -string "${pair#*=}" "$base/Contents/Info.plist"
done
echo 'int main(){return 0;}' > "$work/base.c"; clang -o "$base/Contents/MacOS/Base" "$work/base.c"

echo outside > "$s/outside.txt"; mark "$s/outside.txt"
cp -R "$base" "$s/Unsigned.app"; codesign --remove-signature "$s/Unsigned.app/Contents/MacOS/Base"; mark "$s/Unsigned.app"
codesign -s - --force "$base" 2>/dev/null
for name in Local Broken Swapped folder/Nested $'Line\nBreak'; do cp -R "$base" "$s/$name.app"; done
cp -R "$base" "$s/AdHoc.app"; ln -s "$s/outside.txt" "$s/AdHoc.app/Contents/Resources/link"
codesign -s - --force "$s/AdHoc.app" 2>/dev/null; mark "$s/AdHoc.app/Contents/Info.plist"
echo extra > "$s/Broken.app/Contents/Resources/extra.txt"
for name in AdHoc Broken Swapped folder/Nested $'Line\nBreak'; do mark "$s/$name.app"; done
pkgbuild --quiet --nopayload --identifier test.doorman.pkg --version 1 "$s/Sample.pkg"; mark "$s/Sample.pkg"

# Copy a small notarized app, if there is one, to test real developer signatures.
while read -r _ app; do
  if spctl --assess -vv --type execute "$app" 2>&1 | grep -q "source=Notarized Developer ID"; then
    cp -R "$app" "$s/Notarized.app"; xattr -cr "$s/Notarized.app"; cp -R "$s/Notarized.app" "$s/Tampered.app"
    echo extra > "$s/Tampered.app/Contents/Resources/doorman-test.txt"
    mark "$s/Notarized.app"; mark "$s/Tampered.app"; break
  fi
done < <(du -sk /Applications/*.app 2>/dev/null | sort -n | awk '$1 < 60000')

swiftc -swift-version 6 -default-isolation MainActor Sources/Gatekeeper.swift Tests/main.swift -o "$work/tests"
"$work/tests" "$s"
