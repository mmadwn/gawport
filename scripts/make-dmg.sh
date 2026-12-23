#!/bin/bash
# Pack build/Gawport.app into build/Gawport.dmg for a GitHub release. The name has no version:
# the site and the README link to releases/latest/download/Gawport.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/check.sh
VERSION="$(cat VERSION)"
DMG="build/Gawport.dmg"
STAGE="$(mktemp -d)"
trap 'rm -r "$STAGE"' EXIT
chmod 755 "$STAGE"  # mktemp makes it private
cp -R build/Gawport.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp docs/OPENING.txt "$STAGE/Read Me First.txt"
hdiutil create -quiet -volname "Gawport $VERSION" -srcfolder "$STAGE" -fs APFS -format ULFO -ov "$DMG"
hdiutil verify -quiet "$DMG"
(cd build && shasum -a 256 Gawport.dmg | tee Gawport.dmg.sha256)
