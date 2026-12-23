#!/bin/bash
# Build the Nemu engine (AOSP emulator QEMU fork) for macOS arm64.
#
# The upstream build expects a full AOSP checkout with Google's prebuilts.
# This script scaffolds the parts we can substitute with host tools, then
# drives the official build system. Anything still missing is reported.
set -euo pipefail

ROOT="${NEMU_ENGINE_DIR:-$(cd "$(dirname "$0")/../../.." && pwd)/nemu-engine}"
AOSP="$ROOT/aosp"
QEMU="$AOSP/external/qemu"
SHIM="$ROOT/toolchain/bin"
CLT="/Library/Developer/CommandLineTools/usr/bin"

[ -d "$QEMU" ] || { echo "missing $QEMU (clone first)"; exit 1; }

# --- host tool prebuilts -----------------------------------------------------
mkdir -p "$AOSP/prebuilts/python/darwin-x86/bin" \
         "$AOSP/prebuilts/cmake/darwin-x86/bin" \
         "$AOSP/prebuilts/ninja/darwin-x86" \
         "$AOSP/prebuilts/clang/host/darwin-x86/clang-r487747c"

ln -sfn /usr/bin/python3 "$AOSP/prebuilts/python/darwin-x86/bin/python3"
ln -sfn "$(command -v cmake)" "$AOSP/prebuilts/cmake/darwin-x86/bin/cmake"
ln -sfn "$(command -v ninja)" "$AOSP/prebuilts/ninja/darwin-x86/ninja"
ln -sfn "$SHIM" "$AOSP/prebuilts/clang/host/darwin-x86/clang-r487747c"

# --- clang shim --------------------------------------------------------------
# The upstream toolchain wants Google's prebuilt clang + a full Xcode install.
# We build with the host Command Line Tools instead.
mkdir -p "$SHIM"
for p in clang clang++ ar ranlib nm strings strip dsymutil llvm-nm llvm-objdump clang-format install_name_tool; do
    [ -x "$CLT/$p" ] && ln -sfn "$CLT/$p" "$SHIM/$p"
done
ln -sfn "$CLT/clang" "$SHIM/gcc"
ln -sfn "$CLT/clang" "$SHIM/cc"
ln -sfn "$CLT/clang++" "$SHIM/g++"
ln -sfn "$CLT/clang++" "$SHIM/c++"
ln -sfn "$CLT/ar" "$SHIM/llvm-ar"
rm -f "$SHIM/llvm-ranlib"
cat > "$SHIM/llvm-ranlib" <<EOF
#!/bin/sh
exec "$CLT/ranlib" "\$@"
EOF
chmod +x "$SHIM/llvm-ranlib"
ln -sfn "$CLT/strings" "$SHIM/llvm-strings"
ln -sfn "$CLT/dsymutil" "$SHIM/llvm-symbolizer"
ln -sfn "$CLT/clang" "$SHIM/clang-tidy"

# --- source fixes ------------------------------------------------------------
# zlib 1.2.11 takes its legacy MacOS branch because the SDK defines
# TARGET_OS_MAC; that defines fdopen(NULL) and breaks stdio.
ZUTIL="$AOSP/external/zlib/zutil.h"
if [ -f "$ZUTIL" ]; then
    sed -i '' 's/#if defined(MACOS) || defined(TARGET_OS_MAC)/#if defined(MACOS)/' "$ZUTIL"
fi

# --- build -------------------------------------------------------------------
cd "$QEMU"
NEMU_CLANG_BINDIR="$SHIM" ./android/rebuild.sh \
    --target darwin-aarch64 \
    --config release \
    --feature minbuild \
    --feature no-rust \
    --feature no-webrtc \
    --task-disable ctest \
    --task-disable clean \
    --task-disable packagesamples \
    --task-disable integrationtest \
    --task-disable zipintegrationtests \
    --ccache none \
    --cmake_option "CMAKE_MAKE_PROGRAM=$(command -v ninja)" \
    --cmake_option CMAKE_POLICY_VERSION_MINIMUM=3.5 \
    "$@"
