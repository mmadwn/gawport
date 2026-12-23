# Gawport

![SuperTuxKart running in a Gawport window](site/img/player.webp)

Android apps and games on a Mac, in windows of their own. Gawport runs Google's
Android Emulator without its interface, reads its frames from shared memory and
draws them with Metal, and sends keyboard, mouse and gamepad back.

It is a personal project, with a [page of its own](https://mmadwn.github.io/gawport/).
The measurements in `docs/PERFORMANCE.md` come from
one machine (Apple M5, 16 GB, macOS 26.5.2).

## Install

You need a Mac with Apple silicon, macOS 13 or later, and about 12 GB of free
space.

1. [Download Gawport](https://github.com/mmadwn/gawport/releases/latest/download/Gawport.dmg)
   (15 MB), open the disk image and drag Gawport into Applications.
2. Open it. macOS says it cannot check the app, because Gawport is not signed with
   a paid Apple developer account. Click Done, then open System Settings ›
   Privacy & Security and click Open Anyway. You do this once.
3. Gawport shows Google's terms and downloads the emulator and an Android image
   (about 2.4 GB) straight from Google. No terminal, Java or Android Studio.

Gawport keeps these in its own folder and leaves an Android Studio on the same Mac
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
  `gawport`.

What it does not:

- Run every game. Some refuse emulators, and Gawport does not hide that it is one.
- Go faster than the instance's refresh rate: 60, 90 or 120.
- Run Godot 4.7 games before macOS 26: their shaders need more samplers than
  MoltenVK has (godotengine/godot#123421).
- Shrink an instance's disk file after apps are deleted. The space is reused
  inside the instance, but the emulator's disk does not report it back.

## Build

You need a Swift 6.2 toolchain. The Xcode Command Line Tools are enough.

```sh
./scripts/make-app.sh        # release build, assembles build/Gawport.app
./scripts/check.sh           # the merge gate: tests, app bundle, signature
./scripts/make-dmg.sh        # the disk image for a release
```

`make-app.sh` puts the CLI into the bundle:

```sh
alias gawport=$PWD/build/Gawport.app/Contents/MacOS/gawport
gawport setup                # what is missing, and Google's terms
gawport create Pixel --device pixel_9 --profile high
gawport boot Pixel --wait
gawport install Pixel game.xapk
```

Run `gawport` without arguments for the full list. State lives in
`~/Library/Application Support/Gawport/`, logs in `~/Library/Logs/Gawport/`.

## The engine

Gawport runs Google's Android Emulator. It is tested with 37.3.10 and accepts
versions from 37.2.12 up to it. Older ones are refused because they can crash
while streaming on Apple silicon.

From version 0.2.1, setup downloads 37.3.10, also when Google already has a later
one. If Google no longer has that file, setup takes what Google offers instead
and marks it as untested. An emulator in `ANDROID_SDK_ROOT`, `ANDROID_HOME` or
Android Studio's SDK will do as well. A later version than 37.3.10 is only used
when there is no other, or when you pick it.

Settings (⌘,) or `gawport engine` shows which one is in use and whether it is
tested, and lets you pick another, including a local build.

A patched fork used to be the engine. The official emulator has caught up, so
the fork is retired; its build scripts are kept in `tools/engine-fork/`.

## How it works

```
GawportApp (GUI) ──┐
                   ├── GawportCore ── spawns emulator / qemu-system-aarch64 (gRPC + token)
gawport (CLI) ─────┘                       │
                                           │ gRPC: EmulatorController
GawportGRPC ── streamScreenshot (MMAP) ────┘
   │
   └── shared mmap region ── MTLBuffer(bytesNoCopy) ── Metal texture ── CAMetalLayer
```

- `GawportCore` owns instances and their AVD files, the engine process and its boot
  lifecycle, downloads from Google, and the on-disk paths.
- `GawportGRPC` is the emulator-controller client. It asks for frames with the
  MMAP transport, so the engine writes pixels into a region the client mapped,
  and the player wraps that region in an `MTLBuffer` without a copy. When the
  row stride is not aligned, or `GAWPORT_NO_MMAP` is set, it falls back to
  uploading the protobuf payload.
- `GawportInput` turns mouse and keyboard into touches and keys, with or without a
  keymap; `DisplayGeometry` in `GawportCore` maps both to the guest's panel.
- `gawport` and `GawportApp` share `GawportCore`, so the GUI picks up instances the
  CLI boots or stops.
- `tools/gpu-offbench/` holds the offscreen GPU benchmarks behind the numbers in
  `docs/PERFORMANCE.md`.

Useful environment variables: `GAWPORT_STREAM_STATS=1` logs FPS and frame-time
percentiles every second, `GAWPORT_NO_AUDIO=1` and `GAWPORT_NO_SNAPSHOT=1` turn those
off.

## License

Gawport is released under the MIT License; see [LICENSE](LICENSE).

Two parts of the repository come from other projects and keep their own
licenses:

- `Sources/GawportGRPC/Generated/` is generated from the Android emulator's
  `emulator_controller.proto` (Copyright The Android Open Source Project) and
  stays under the Apache License 2.0, as its header states.
- `tools/engine-fork/` modifies files in the AOSP emulator, gfxstream and a
  vendored JSON library, and quotes lines from them. Those changes fall under
  the license of each file they modify, not under MIT.
