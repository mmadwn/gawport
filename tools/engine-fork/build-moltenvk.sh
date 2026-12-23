#!/bin/bash
# Build MoltenVK (our Vulkan-on-Metal driver) and install it over the
# prebuilt copy used by the engine.
#
# Pinned to the commit that produced 1.4.3. CPM fetches SPIRV-Cross /
# SPIRV-Tools / glslang / Volk / Vulkan-Headers at configure time.
set -euo pipefail

ROOT="${NEMU_ENGINE_DIR:-$(cd "$(dirname "$0")/../../.." && pwd)/nemu-engine}"
SHA="${MOLTENVK_SHA:-5189f8de86ec365860f63bf1da736815cfaea5cd}"
SRC="$ROOT/vendor/MoltenVK"
BUILD="$ROOT/build/moltenvk"
PREFIX="$ROOT/aosp/prebuilts/android-emulator-build/common/vulkan/darwin-aarch64"
OBJS="$ROOT/aosp/external/qemu/objs"

if [ ! -d "$SRC/.git" ]; then
    mkdir -p "$(dirname "$SRC")"
    git init -q "$SRC"
    git -C "$SRC" remote add origin https://github.com/KhronosGroup/MoltenVK
    git -C "$SRC" fetch -q --depth 1 origin "$SHA"
    git -C "$SRC" checkout -q FETCH_HEAD
fi

cmake -S "$SRC" -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build "$BUILD" -j "$(sysctl -n hw.ncpu)"

LIB="$(ls "$BUILD"/MoltenVK/libMoltenVK.*.dylib | head -1)"
[ -d "$PREFIX" ] || { echo "missing prebuilt prefix: $PREFIX"; exit 1; }
cp "$LIB" "$PREFIX/libMoltenVK.dylib"
if [ -d "$OBJS/lib64/vulkan" ]; then
    cp "$LIB" "$OBJS/lib64/vulkan/libMoltenVK.dylib"
fi
echo "installed $(basename "$LIB") -> $PREFIX/libMoltenVK.dylib"
