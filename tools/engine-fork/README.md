# The retired engine fork

Gawport, then called Nemu, ran on this patched build of the Android Emulator
(AOSP `emu-36-1`) until the official 37.3.10 matched it; the numbers are in
`docs/PERFORMANCE.md`. Nothing here is needed to use Gawport. It is kept, with
its old names, so the build can be reproduced.

The tree goes to `../nemu-engine` next to this repository, or to
`NEMU_ENGINE_DIR`. It takes about 17 GB.

```sh
./sync-aosp-deps.sh        # fetch the AOSP projects pinned by the manifest
./configure.sh             # wrap the host toolchain, configure and build
./build-vulkan-loader.sh   # optional: newer Vulkan loader
./build-moltenvk.sh        # optional: newer MoltenVK
./build.sh                 # apply the patches, rebuild, stage the runtime files
gawport engine <tree>/aosp/external/qemu/objs/qemu/darwin-aarch64/qemu-system-aarch64-headless
```

`display-oriented.sh` expects the layer capture of
[google/gfxstream#254](https://github.com/google/gfxstream/pull/254) in
`aosp/hardware/google/gfxstream`. The qemu side is published as
[mmadwn/nemu-qemu](https://github.com/mmadwn/nemu-qemu). The patches fall under
the licenses of the files they change, not under MIT.
