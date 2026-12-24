#!/bin/bash
# The gate before every merge. CI runs exactly this script.
set -euo pipefail
cd "$(dirname "$0")/.."

for SCRIPT in scripts/*.sh tools/*/*.sh; do bash -n "$SCRIPT"; done
shasum -a 256 -c --status Resources/guest-helper.sha256 || { echo "Helper.java has changed: run scripts/make-guest-helper.sh" >&2; exit 1; }
swift build
swift run GawportTests
./scripts/make-app.sh
echo "check.sh: all green"
