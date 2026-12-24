#!/bin/bash
# The gate before every merge. CI runs exactly this script.
set -euo pipefail
cd "$(dirname "$0")/.."

for SCRIPT in scripts/*.sh tools/*/*.sh; do bash -n "$SCRIPT"; done
shasum -a 256 -c --status Resources/guest-helper.sha256 || { echo "Helper.java has changed: run scripts/make-guest-helper.sh" >&2; exit 1; }
# The whole list, so that a file that came or went counts too, and the built app itself.
{ find tools/gawport-home -type f ! -name .DS_Store | LC_ALL=C sort; echo Resources/gawport-home.apk; } | xargs shasum -a 256 | cmp -s - Resources/gawport-home.sha256 || { echo "tools/gawport-home or its app has changed: run scripts/make-gawport-home.sh" >&2; exit 1; }
swift build
swift run GawportTests
./scripts/make-app.sh
echo "check.sh: all green"
