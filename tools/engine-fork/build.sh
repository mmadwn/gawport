#!/bin/bash
# Build the forked engine and stage every file it loads at launch.
#
# `install_prep/all` is the aggregate target that both links the binaries and
# copies the runtime payload into objs/: lib64/*.dylib (gfxstream backend,
# shader translator, ...), lib64/qt/lib (real files, not a link), lib64/vulkan
# (loader + MoltenVK + ICDs), lib/advancedFeatures.ini and the pc-bios images.
# Building only `qemu-system-aarch64` skips all of that and the launcher either
# fails in dyld or panics in init.
#
set -euo pipefail

ROOT="${NEMU_ENGINE_DIR:-$(cd "$(dirname "$0")/../../.." && pwd)/nemu-engine}"
OBJS="$ROOT/aosp/external/qemu/objs"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"

if [ ! -f "$OBJS/build.ninja" ]; then
    echo "engine not configured: $OBJS/build.ninja" >&2
    echo "run configure.sh first, or set NEMU_ENGINE_DIR." >&2
    exit 1
fi

for PATCH in display-oriented snapshot-skip-keep; do "$(dirname "$0")/$PATCH.sh"; done

ninja -C "$OBJS" -j "$JOBS" install_prep/all

missing=0
for f in \
    qemu/darwin-aarch64/qemu-system-aarch64 \
    lib64/libgfxstream_backend.dylib \
    lib64/libshadertranslator.dylib \
    lib64/libandroid-emu-shared.dylib \
    lib64/libimage_converter.dylib \
    lib64/qt/lib/libQt6CoreAndroidEmu.6.5.3.dylib \
    lib64/vulkan/MoltenVK_icd.json \
    lib/advancedFeatures.ini; do
    if [ ! -e "$OBJS/$f" ]; then
        echo "missing after build: $OBJS/$f" >&2
        missing=1
    fi
done
[ "$missing" -eq 0 ] || exit 1

echo "engine ready: $OBJS/qemu/darwin-aarch64/qemu-system-aarch64"
