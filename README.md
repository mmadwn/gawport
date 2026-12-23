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

- Create, boot, cold-boot, stop and delete instances. The disk of a deleted
  instance stays in the Trash until you empty it, and Undo restores the last
  deleted instance for a minute.
- Several instances at once. A two-instance soak (a GLES racing game on one, a
  Vulkan compute stress on the other) ran 900 s with no crashes.
- Quick-boot snapshots, named snapshots, APK install, app launch, logcat and a
  log viewer.
- A player that follows the guest: landscape games turn the window, the stream
  carries as many pixels as the window shows, and 120 Hz instances run games at
  up to 120 FPS.
- The Mac keyboard types into Android, with the clipboard shared both ways.
  Game controls map keys and mouse buttons to touches, per instance.
- Guest Vulkan through gfxstream, on KosmicKrisp (macOS 26) or MoltenVK. The
  Godot 4.3 and 4.7 `3d/platformer` demos hold 60 FPS at 1600x720.

What does not:

- No uncapped frame rate. Vsync cannot be turned off on this stack, so games
  stop at the instance's refresh rate: 60, 90 or 120.
- Godot 4.7 games fail on MoltenVK, so they need macOS 26: their scene shader
  binds 17 samplers and MoltenVK allows 16 (godotengine/godot#123421).
- There is no prebuilt release and no signed app. You build it yourself.

## Requirements

- macOS 13 or later on Apple silicon. Instances use the arm64 system image.
- A Swift 6.2 toolchain. The Xcode Command Line Tools are enough; Xcode is not
  needed.
- The Android SDK, found through `ANDROID_SDK_ROOT`, `ANDROID_HOME` or
  `~/Library/Android/sdk`, with:
  - `emulator` 37.2.12 or later, `platform-tools` and `cmdline-tools/latest`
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

Nemu runs Google's Android Emulator from your SDK, the newest version it finds.
Settings (⌘,) or `nemuctl engine` shows which one is in use and lets you pick
another, including a local build. Versions before 37.2.12 are refused because
they can crash while streaming on Apple silicon.

A patched fork used to be the engine. The official emulator has caught up, so
the fork is retired; its build scripts are kept in `tools/engine-fork/`.

## How it works

```
NemuApp (GUI) ─────┐
                   ├── NemuCore ── spawns emulator / qemu-system-aarch64 (gRPC + token)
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
- `NemuInput` turns mouse and keyboard into touches and keys, with or without a
  keymap; `DisplayGeometry` in `NemuCore` maps both to the guest's panel.
- `nemuctl` and `NemuApp` share `NemuCore`, so the GUI picks up instances the
  CLI boots or stops.
- `tools/gpu-offbench/` holds the offscreen GPU benchmarks behind the numbers in
  `docs/PERFORMANCE.md`.

Useful environment variables: `NEMU_STREAM_STATS=1` logs FPS and frame-time
percentiles every second, `NEMU_NO_AUDIO=1` and `NEMU_NO_SNAPSHOT=1` turn those
off.

## Related

- `docs/MUMU-FLOW.md`: notes comparing Nemu's launch flow with MuMu Player Pro.

## License

Nemu is released under the MIT License; see [LICENSE](LICENSE).

Two parts of the repository come from other projects and keep their own
licenses:

- `Sources/NemuGRPC/Generated/` is generated from the Android emulator's
  `emulator_controller.proto` (Copyright The Android Open Source Project) and
  stays under the Apache License 2.0, as its header states.
- `tools/engine-fork/` modifies files in the AOSP emulator, gfxstream and a
  vendored JSON library, and quotes lines from them. Those changes fall under
  the license of each file they modify, not under MIT.
