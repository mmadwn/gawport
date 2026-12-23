#!/bin/bash
# Pack build/Nemu.app into build/Nemu-<version>.dmg for a GitHub release.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/check.sh
VERSION="$(cat VERSION)"
DMG="build/Nemu-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -r "$STAGE"' EXIT
chmod 755 "$STAGE"  # mktemp makes it private
cp -R build/Nemu.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp docs/OPENING.txt "$STAGE/Read Me First.txt"
hdiutil create -quiet -volname "Nemu $VERSION" -srcfolder "$STAGE" -fs APFS -format ULFO -ov "$DMG"
hdiutil verify -quiet "$DMG"
shasum -a 256 "$DMG" | tee "$DMG.sha256"
