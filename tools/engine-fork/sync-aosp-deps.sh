#!/bin/bash
# Fetch the AOSP projects the emulator build actually needs, pinned by the
# emu-36-1 manifest. Prebuilt repos are sparse-checked out for darwin only.
set -uo pipefail

ROOT="${NEMU_ENGINE_DIR:-$(cd "$(dirname "$0")/../../.." && pwd)/nemu-engine}"
MANIFEST="$(dirname "$0")/manifest-emu-36-1.xml"
mkdir -p "$ROOT"
BASE="https://android.googlesource.com"
TSV="$(mktemp)"

[ -f "$MANIFEST" ] || { echo "missing $MANIFEST"; exit 1; }

python3 - "$MANIFEST" > "$TSV" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
for match in re.finditer(r'<project\s+([^>]+?)\s*/?>', text):
    attrs = dict(re.findall(r'(\w+)="([^"]*)"', match.group(1)))
    if "path" in attrs and "name" in attrs:
        print(attrs["path"], attrs["name"], attrs.get("revision", ""), attrs.get("groups", ""))
PY

WANT='^(device/generic/(goldfish-opengl|vulkan-cereal)|device/google/cuttlefish|external/(abseil-cpp|angle|astc-codec|bison|boringssl|cares|curl|dtc|flatbuffers|flex|fmtlib|gfxstream-protocols|glib|google-benchmark|google-breakpad|googletest|grpc|libpng|libslirp|libusb|libxml2|lz4|m4|nasm|perfetto|protobuf|qemu|rapidjson|regex-re2|tink|tinyobjloader|virglrenderer|webrtc|wpa_supplicant_8|zlib)|frameworks/native|packages/modules/Bluetooth|hardware/google/(aemu|gfxstream)|prebuilts/android-emulator-build/(common|qemu-android-deps|qt)|tools/netsim)$'

while read -r path name rev groups; do
    echo "$path" | grep -Eq "$WANT" || continue
    if [ -n "$groups" ] && echo "$groups" | grep -q notdefault && ! echo "$groups" | grep -q platform-darwin; then
        echo "skip(group) $path"; continue
    fi
    dest="$ROOT/aosp/$path"
    if [ -d "$dest/.git" ]; then echo "= $path"; continue; fi
    [ -e "$dest" ] && rm -rf "$dest"
    mkdir -p "$(dirname "$dest")"
    tmp="${dest}.tmp"; rm -rf "$tmp"; mkdir -p "$tmp"

    ok=0
    if echo "$path" | grep -q '^prebuilts/android-emulator-build/'; then
        if ( cd "$tmp" && git init -q && git remote add origin "$BASE/$name" \
             && git config core.sparseCheckout true \
             && git config remote.origin.promisor true \
             && git config remote.origin.partialclonefilter blob:none \
             && printf '/*\n/**/darwin-aarch64/**\n/**/darwin-aarch64-nowebengine/**\n' > .git/info/sparse-checkout \
             && git fetch -q --depth 1 --filter=blob:none origin "$rev" && git checkout -q FETCH_HEAD ); then ok=1; fi
    else
        if ( cd "$tmp" && git init -q && git remote add origin "$BASE/$name" \
             && git fetch -q --depth 1 origin "$rev" && git checkout -q FETCH_HEAD ); then ok=1; fi
    fi

    if [ "$ok" = 1 ]; then mv "$tmp" "$dest"; echo "ok $path"; else echo "FAIL $path"; rm -rf "$tmp"; fi
done < "$TSV"
rm -f "$TSV"
echo "sync done"
