#!/bin/bash
# The gate before every merge. CI runs exactly this script.
set -euo pipefail
cd "$(dirname "$0")/.."

for SCRIPT in scripts/*.sh tools/*/*.sh; do bash -n "$SCRIPT"; done
swift build
swift run NemuTests
./scripts/make-app.sh
codesign --verify --strict build/Nemu.app
echo "check.sh: all green"
