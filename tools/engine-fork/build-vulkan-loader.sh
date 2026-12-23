#!/bin/bash
# Build the Khronos Vulkan loader from source and install it over the
# prebuilt copy used by the engine.
set -euo pipefail

ROOT="${NEMU_ENGINE_DIR:-$(cd "$(dirname "$0")/../../.." && pwd)/nemu-engine}"
TAG="${VK_TAG:-v1.4.370}"
VENDOR="$ROOT/vendor"
HEADERS="$VENDOR/Vulkan-Headers"
LOADER="$VENDOR/Vulkan-Loader"
HBUILD="$ROOT/build/vulkan-headers"
LBUILD="$ROOT/build/vulkan-loader"
HINSTALL="$ROOT/build/vulkan-headers-install"
PREFIX="$ROOT/aosp/prebuilts/android-emulator-build/common/vulkan/darwin-aarch64"
OBJS="$ROOT/aosp/external/qemu/objs"

clone_at() {
    local dir="$1" url="$2"
    if [ ! -d "$dir/.git" ]; then
        mkdir -p "$(dirname "$dir")"
        git init -q "$dir"
        git -C "$dir" remote add origin "$url"
        git -C "$dir" fetch -q --depth 1 origin "refs/tags/$TAG"
        git -C "$dir" checkout -q FETCH_HEAD
    fi
}

clone_at "$HEADERS" https://github.com/KhronosGroup/Vulkan-Headers
clone_at "$LOADER" https://github.com/KhronosGroup/Vulkan-Loader

cmake -S "$HEADERS" -B "$HBUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$HINSTALL" \
    -DVULKAN_HEADERS_ENABLE_TESTS=OFF
cmake --build "$HBUILD" --target install

cmake -S "$LOADER" -B "$LBUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DVULKAN_HEADERS_INSTALL_DIR="$HINSTALL" \
    -DBUILD_TESTS=OFF \
    -DUPDATE_DEPS=OFF
cmake --build "$LBUILD" -j "$(sysctl -n hw.ncpu)"

LIB="$(ls "$LBUILD"/loader/libvulkan.*.dylib | head -1)"
[ -d "$PREFIX" ] || { echo "missing prebuilt prefix: $PREFIX"; exit 1; }
[ -f "$PREFIX/libvulkan.dylib" ] && cp -n "$PREFIX/libvulkan.dylib" "$PREFIX/libvulkan.google.dylib"
cp "$LIB" "$PREFIX/libvulkan.dylib"
if [ -d "$OBJS/lib64/vulkan" ]; then
    cp -n "$OBJS/lib64/vulkan/libvulkan.dylib" "$OBJS/lib64/vulkan/libvulkan.google.dylib" 2>/dev/null || true
    cp "$LIB" "$OBJS/lib64/vulkan/libvulkan.dylib"
fi
echo "installed $(basename "$LIB") ($TAG) -> $PREFIX/libvulkan.dylib"
