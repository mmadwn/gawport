# Nemu

A macOS client for the Android emulator, written in Swift. Nemu starts the
emulator headless, pulls frames over the emulator's gRPC controller into a
shared memory region, and draws them with Metal without copying them. Touch
and key events go back over the same gRPC link. Sound plays through the
engine's own CoreAudio output.

It is a personal project and it is experimental. Every measurement in
`docs/PERFORMANCE.md` comes from one machine (Apple M5, 16 GB, macOS 26.5.2).

## Status

What works, with the evidence in `docs/PERFORMANCE.md` and the git history.
The measurements were taken with the patched engine described below.

- Create, boot, cold-boot, stop and delete instances. The disk of a deleted
  instance stays in the Trash until you empty it, and Undo restores the last
  deleted instance for a minute.
- Several instances at once. A two-instance soak (a GLES racing game on one, a
  Vulkan compute stress on the other) ran 900 s with no crashes.
- Quick-boot snapshots, named snapshots, APK install, app launch, logcat and a
  log viewer.
- Keyboard-to-touch keymaps per instance, fullscreen, Android hardware buttons,
  screenshots.
- Guest Vulkan through gfxstream and MoltenVK. The Godot 4.3 `3d/platformer`
  demo holds 60 FPS at 180 draw calls, and 60 FPS up to 3840x2160.

What does not:

- No uncapped frame rate. Vsync cannot be turned off on this stack, so games
  stop at 60 FPS (see "Why uncapped FPS is not reachable" in
  `docs/PERFORMANCE.md`).
- The same demo built with Godot 4.7 fails on MoltenVK: its scene shader binds
  17 samplers and Metal allows 16 per stage (godotengine/godot#123421).
- There is no prebuilt release and no signed app. You build it yourself.
- The patched engine is not built or shipped from this repo. See
  [The engine](#the-engine).

## Requirements

- macOS 13 or later on Apple silicon. Instances use the arm64 system image.
- A Swift 6 toolchain. The Xcode Command Line Tools are enough; Xcode is not
  needed.
- The Android SDK, found through `ANDROID_SDK_ROOT`, `ANDROID_HOME` or
  `~/Library/Android/sdk`, with:
  - `emulator`, `platform-tools` and `cmdline-tools/latest`
  - the system image `system-images;android-36.1;google_apis_playstore;arm64-v8a`
    (the default for new instances; install it with `sdkmanager`)
- A Java runtime for `avdmanager`, found through `JAVA_HOME`, Android Studio's
  bundled JBR, Homebrew `openjdk` or `PATH`.

## Build and run

```sh
swift run NemuTests          # unit checks (a plain executable, no XCTest)
./scripts/make-app.sh        # release build, assembles build/Nemu.app (ad-hoc signed)
open build/Nemu.app
```

An app started with `open` does not see your shell's environment, so it finds
the SDK at `~/Library/Android/sdk`. To use another location, start the binary
from a shell with `ANDROID_SDK_ROOT` set:
`build/Nemu.app/Contents/MacOS/NemuApp`.

`make-app.sh` also copies the CLI into the bundle:

```sh
build/Nemu.app/Contents/MacOS/nemuctl create Pixel --ram 4096 --cores 4
build/Nemu.app/Contents/MacOS/nemuctl boot Pixel --wait
build/Nemu.app/Contents/MacOS/nemuctl install Pixel app.apk
build/Nemu.app/Contents/MacOS/nemuctl shot Pixel frame.png
```

Run `nemuctl` with no arguments for the full command list. To open one
instance straight into its player window:

```sh
build/Nemu.app/Contents/MacOS/NemuApp --player Pixel
```

State lives in `~/Library/Application Support/Nemu/` and logs in
`~/Library/Logs/Nemu/`.

## The engine

By default Nemu launches the SDK's `emulator`. Some features depend on engine
changes that stock builds do not have:

| Feature | Where the change lives |
|---|---|
| Stream the app's own HWC layer instead of the composed screen (`GFXSTREAM_CAPTURE_LAYER`) | gfxstream, proposed upstream as [google/gfxstream#254](https://github.com/google/gfxstream/pull/254) (open) |
| Frames that arrive already in display orientation (`GFXSTREAM_DISPLAY_ORIENTED`) | `tools/engine-patches/display-oriented.sh` |
| Keep the last quick-boot snapshot when a save is skipped | `tools/engine-patches/snapshot-skip-keep.sh` |

Nemu sets both `GFXSTREAM_*` variables when it boots an instance. A stock
engine ignores them.

The qemu side of these patches is published as
[mmadwn/nemu-qemu](https://github.com/mmadwn/nemu-qemu), a fork of AOSP
`platform/external/qemu` at `emu-36-1-release`. Configuring the AOSP emulator
tree itself is not documented here.

With a configured tree at `../nemu-engine`:

```sh
./scripts/build-engine.sh
```

It applies the patch scripts (they are idempotent), builds the
`install_prep/all` target and checks that the runtime files were staged.
Building only `qemu-system-aarch64` is not enough: the dylibs, Qt, the Vulkan
loader and `advancedFeatures.ini` are missing and the engine fails at launch.
`build-engine.sh` reads `NEMU_ENGINE_DIR`, but the patch scripts always look
for `../nemu-engine`, so keep the engine there. `display-oriented.sh` expects
the gfxstream change from #254 to be applied first.

Then point Nemu at the built binary:

```sh
NEMU_ENGINE_BIN=../nemu-engine/aosp/external/qemu/objs/qemu/darwin-aarch64/qemu-system-aarch64 \
  build/Nemu.app/Contents/MacOS/NemuApp
```

## How it works

```
NemuApp (AppKit) ──┐
                   ├── NemuCore ── spawns emulator / qemu-system-aarch64 (-grpc <port>)
nemuctl (CLI) ─────┘                    │
                                        │ gRPC: EmulatorController
NemuGRPC ── streamScreenshot (MMAP) ────┘
   │
   └── shared mmap region ── MTLBuffer(bytesNoCopy) ── Metal texture ── CAMetalLayer
```

- `NemuCore` owns instances, AVD creation through `avdmanager`, the engine
  process and its boot lifecycle, and the on-disk paths.
- `NemuGRPC` is the emulator-controller client. It asks for frames with the
  MMAP transport, so the engine writes pixels into a region the client mapped,
  and the player wraps that region in an `MTLBuffer` without a copy. When the
  row stride is not aligned, or `NEMU_NO_MMAP` is set, it falls back to
  uploading the protobuf payload.
- `NemuInput` holds the keymap model; the AppKit overlay lives in `NemuApp`.
- `nemuctl` and `NemuApp` share `NemuCore`, so the GUI picks up instances the
  CLI boots or stops.
- `tools/gpu-offbench/` holds the offscreen GPU benchmarks behind the numbers in
  `docs/PERFORMANCE.md`.

Useful environment variables: `NEMU_STREAM_STATS=1` logs FPS and frame-time
percentiles every second, `NEMU_STREAM_WIDTH` overrides the stream width,
`NEMU_NO_AUDIO=1` and `NEMU_NO_SNAPSHOT=1` turn those off.

## Related

- [mmadwn/nemu-qemu](https://github.com/mmadwn/nemu-qemu): the qemu fork the
  engine builds from.
- [google/gfxstream#254](https://github.com/google/gfxstream/pull/254): the
  layer-capture change, proposed upstream.
- `docs/MUMU-FLOW.md`: notes comparing Nemu's launch flow with MuMu Player Pro.

## License

Nemu is released under the MIT License; see [LICENSE](LICENSE).

Two parts of the repository come from other projects and keep their own
licenses:

- `Sources/NemuGRPC/Generated/` is generated from the Android emulator's
  `emulator_controller.proto` (Copyright The Android Open Source Project) and
  stays under the Apache License 2.0, as its header states.
- `tools/engine-patches/` modifies files in the AOSP emulator, gfxstream and a
  vendored JSON library, and quotes lines from them. Those changes fall under
  the license of each file they modify, not under MIT.
