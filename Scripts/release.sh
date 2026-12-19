#!/bin/bash
# Tests, builds and publishes the version in Info.plist as a GitHub release.
# Commit and push first. To release again, raise CFBundleShortVersionString.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=ShalalaX/doorman
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
tag="v$version"

die() { echo "$*" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || die "Commit your changes first."
git fetch -q origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "Push your changes first."
! gh release view "$tag" -R "$repo" >/dev/null 2>&1 || die "$tag is already released. Raise the version in Info.plist."

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
Tests/run.sh > "$work/tests.log" 2>&1 & tests=$!
./build.sh
wait $tests || { cat "$work/tests.log"; die "Tests failed, so nothing was released."; }
tail -1 "$work/tests.log"

ditto -c -k --norsrc --noextattr --noqtn --keepParent Doorman.app "$work/Doorman.zip"
(cd "$work" && shasum -a 256 Doorman.zip > Doorman.zip.sha256 && cat Doorman.zip.sha256)
gh release create "$tag" "$work/Doorman.zip" "$work/Doorman.zip.sha256" -R "$repo" \
  --target "$(git rev-parse HEAD)" --title "Doorman $version" --notes-file Scripts/release-notes.md
