# Nemu

Android apps and games on a Mac, in windows of their own. Nemu runs Google's
Android Emulator without its interface, reads its frames from shared memory and
draws them with Metal, and sends keyboard, mouse and gamepad back.

It is a personal project. The measurements in `docs/PERFORMANCE.md` come from
one machine (Apple M5, 16 GB, macOS 26.5.2).

## Install

You need a Mac with Apple silicon, macOS 13 or later, and about 12 GB of free
space.

1. Download the disk image from [Releases](https://github.com/mmadwn/nemu-mac/releases)
   and drag Nemu into Applications.
2. Open it. macOS says it cannot check the app, because Nemu is not signed with
   a paid Apple developer account. Click Done, then open System Settings ›
   Privacy & Security and click Open Anyway. You do this once.
3. Nemu shows Google's terms and downloads the emulator and an Android image
   (about 2.4 GB) straight from Google. No terminal, Java or Android Studio.

Nemu keeps these in its own folder and leaves an Android Studio on the same Mac
alone. If you already have an SDK, it uses what is there.

## What it does

- **Instances:** several phones side by side, each with its own apps, storage,
  screen, cores, memory and refresh rate. Duplicate them, back them up to a
  file, save named snapshots. Deleted ones go to the Trash.
- **Play:** landscape games turn the window, games run at up to 120 FPS, and the
  stream carries every pixel the window shows. Performance profiles, a frame
  rate per game, a choice of graphics driver, and a mode that slows down the
  instances behind the one you play.
- **Controls:** put buttons, sticks, aimed skills and a camera lock on top of a
  game and bind them to keys, mouse buttons or a gamepad. Buttons can tap by
  themselves. Controls are kept per game and can be shared as files. Record
  macros, or mirror your input to the other players.
- **Type and copy** like on the Mac: the keyboard types while a text field has
  focus, and the clipboard goes both ways.
- **Files and apps:** install APK, APKS, APKM and XAPK by dropping them, share a
  folder, send files to Downloads, record the screen with sound, take
  screenshots, get Android's notifications on the Mac.
- **The phone around the screen:** location, battery, airplane mode, proxy,
  shake, the Mac's camera and microphone, and root for adb on images without the
  Play Store.
- English and Indonesian. Everything that is not interactive is also in
  `nemuctl`.

What it does not:

- Run every game. Some refuse emulators, and Nemu does not hide that it is one.
- Go faster than the instance's refresh rate: 60, 90 or 120.
- Run Godot 4.7 games before macOS 26: their shaders need more samplers than
  MoltenVK has (godotengine/godot#123421).
- Shrink an instance's disk file after apps are deleted. The space is reused
  inside the instance, but the emulator's disk does not report it back.

## Build

You need a Swift 6.2 toolchain. The Xcode Command Line Tools are enough.

```sh
./scripts/make-app.sh        # release build, assembles build/Nemu.app
./scripts/check.sh           # the merge gate: tests, app bundle, signature
./scripts/make-dmg.sh        # the disk image for a release
```

`make-app.sh` puts the CLI into the bundle:

```sh
alias nemuctl=$PWD/build/Nemu.app/Contents/MacOS/nemuctl
nemuctl setup                # what is missing, and Google's terms
nemuctl create Pixel --device pixel_9 --profile high
nemuctl boot Pixel --wait
nemuctl install Pixel game.xapk
```

Run `nemuctl` without arguments for the full list. State lives in
`~/Library/Application Support/Nemu/`, logs in `~/Library/Logs/Nemu/`.

## The engine

Nemu runs Google's Android Emulator, the newest version it finds in its own
folder, in `ANDROID_SDK_ROOT` or `ANDROID_HOME`, or in Android Studio's SDK.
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

- `NemuCore` owns instances and their AVD files, the engine process and its boot
  lifecycle, downloads from Google, and the on-disk paths.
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
