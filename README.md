<img src="site/img/icon-180.png" width="90" alt="">

# Gawport

![SuperTuxKart running in a Gawport window](site/img/player.webp)

Android apps and games on a Mac. Each device is a phone or a tablet in a window of
its own. Gawport runs Google's Android Emulator without its interface, reads its
frames from shared memory and draws them with Metal, and sends keyboard, mouse and
gamepad back.

The name joins "gawai", Indonesian for a device, and "port". A device stands on its
port in Gawport's main window: the port fills while the device starts, and is lit
while it runs.

It is a personal project, with a [page of its own](https://mmadwn.github.io/gawport/).
The measurements in `docs/PERFORMANCE.md` come from
one machine (Apple M5, 16 GB, macOS 26.5.2).

## Install

You need a Mac with Apple silicon and macOS 13 or later. 16 GB of memory is
recommended. Intel Macs do not work.

Version 0.4.0 needs about 25 GB of free space. From version 0.5.0 it is 13 GB, for
one phone and its saved state; with 30 GB there is room for a few big games.

Gawport was only tested on macOS 26.5, on an Apple M5 with 16 GB. Older versions
of macOS and Macs with 8 GB are untested.

1. [Download Gawport](https://github.com/mmadwn/gawport/releases/latest/download/Gawport.dmg)
   (about 13 MB), open the disk image and drag Gawport into Applications.
2. Open it. macOS says it cannot check the app, because Gawport is not signed with
   a paid Apple developer account. Click Done, then open System Settings ›
   Privacy & Security and click Open Anyway. You do this once.
3. Gawport asks you to accept Google's terms and downloads the emulator and Android
   (about 2.4 GB) straight from Google. No terminal, Java or Android Studio.
   Meanwhile you name your first device, which then starts by itself.

Gawport keeps these in its own folder and leaves an Android Studio on the same Mac
alone. If you already have an SDK, it uses what is there.

## What it does

- **Devices:** several phones and tablets side by side, each with its own apps,
  storage, screen, cores, memory and refresh rate. Duplicate them, back them up to
  a file, save named snapshots. Deleted ones go to the Trash. A stopped device keeps
  its last picture. A new device comes with Gawport's home screen and wallpaper; older ones
  keep theirs until you choose Use Gawport's Home Screen in the device's menu.
- **Apps:** the apps of a device with their real names and icons: yours first, then the
  few of Android's own that you need, and the rest behind one row. A click opens one in
  the device's window, and starts the device first if it is off. On a new device Gmail, YouTube,
  Maps and others that came with Android are switched off until you click one.
- **The device's window** has the shape of its screen. A bar sits under the picture,
  not on it: back, home and recents, screenshots, recording, rotation, and whether
  your keys type or play. In full screen it comes when the pointer is near.
- **Play:** landscape games turn the window, games run at up to 120 FPS, and the
  stream carries every pixel the window shows. Performance profiles, a frame rate
  for each app that tells Android it is a game, a choice of graphics driver, and a
  mode that slows down the devices behind the one you play.
- **Game controls:** put buttons, sticks, aimed skills and a camera lock on top of a
  game and bind them to keys, mouse buttons or a gamepad. They show as small key caps
  that leave the game's own buttons visible, and can be hidden. Buttons can tap by
  themselves. Controls are kept per game and can be shared as files. From version 0.4.0,
  Honor of Kings and Otherworld Legends come with their controls in place, and what you
  change stays yours. Record macros, or mirror your input to the other devices.
- **Alternative graphics:** for a game that crashes or draws wrongly, in the menu of its
  icon, from version 0.4.0. PUBG Mobile needs it to start, and has it from the beginning.
  Quit such a game before you stop the device, and the device starts quickly again.
- **Type and copy** like on the Mac: the keyboard types while a text field has
  focus, and the clipboard goes both ways.
- **Files and apps:** install APK, APKS, APKM and XAPK by dropping them, share a
  folder, send files to Downloads, record the screen with sound, take
  screenshots, get Android's notifications on the Mac.
- **The phone around the screen:** location, battery, airplane mode, proxy,
  shake, the Mac's camera and microphone, and root for adb on devices without the
  Play Store.
- **New versions:** from version 0.4.0, a line in the main window says when there is a newer
  Gawport and what has changed. You download and install it yourself.
- English and Indonesian, light and dark. Everything that is not interactive is also
  in `gawport`.

What it does not:

- Run every game. Some refuse emulators, and Gawport does not hide that it is one.
- Go faster than the device's refresh rate: 60, 90 or 120.
- Run Godot 4.7 games before macOS 26: their shaders need more samplers than
  MoltenVK has (godotengine/godot#123421).
- Shrink a device's disk file after apps are deleted. The space is reused
  on the device, but the emulator's disk does not report it back.

## Reporting a problem

From version 0.2.1, Help › Report a Problem… opens the form on GitHub, and
Help › Copy System Details puts the line it asks for on the clipboard. With an
older version, [open an issue](https://github.com/mmadwn/gawport/issues/new/choose)
and say which Gawport, macOS and Mac you have.

## Privacy

Gawport itself sends nothing about you: no usage data, no crash reports, no account.

- **New versions:** from version 0.4.0, Gawport asks GitHub once a day which version is the
  newest. The question is the same from every Mac and does not say which version you have. GitHub
  sees your network address, as every website does. To switch it off, open Settings (⌘,) and turn
  off Check for new versions. Up to 0.3.0, Gawport does not ask.
- **Downloads** come from Google, once you accept its terms. Setup and Settings
  ask Google's server what there is.
- **The emulator** is Google's program. It asks Google for newer versions, and it
  can send usage data. From version 0.2.1, Gawport starts it with usage data
  switched off.
- **Android** on your devices is ordinary Android. It talks to Google like any other,
  and your apps talk to their own servers.
- **From your Mac**, Android gets the camera, the microphone and a shared folder
  only if you turn them on for a device, and the clipboard when you paste.

## Uninstall

Stop your devices, choose Device › Empty Deleted Devices from Trash…, quit
Gawport, and move it from Applications to the Trash. Then delete what it leaves
behind. In Finder, Go › Go to Folder… takes you to each place:

| Place | What is there |
|---|---|
| `~/.android/avd/gawport_…` | your devices, with their apps and data: a folder and a small file for each |
| `~/Library/Application Support/Gawport` | the emulator, Android, the list of devices with their last pictures and app icons, settings, game controls and macros |
| `~/Library/Logs/Gawport` | logs |
| `~/Movies/Gawport Recordings` | screen recordings |
| `~/Pictures/Gawport Screenshots` | screenshots |
| `~/Gawport Shared` | shared folders |
| `~/Library/Preferences/com.mmadwn.gawport.plist`, `~/Library/Caches/com.mmadwn.gawport`, `~/Library/HTTPStorages/com.mmadwn.gawport` | what macOS keeps for the app |

The emulator also leaves small files of its own: in `~/.android`,
`~/.emulator_console_auth_token`, `~/Library/Caches/qemu-system-aarch64`,
`~/Library/Caches/TemporaryItems/avd`, `~/Library/HTTPStorages/qemu-system-aarch64`
and `~/Library/Preferences/com.android.Emulator.plist`. Android Studio's emulator
uses the same ones, so leave them if you have it. Backups are where you saved
them.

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

- `GawportCore` owns the devices (instances, in the code) and their AVD files, the engine process and its boot
  lifecycle, downloads from Google, and the on-disk paths.
- `GawportGRPC` is the emulator-controller client. It asks for frames with the
  MMAP transport, so the engine writes pixels into a region the client mapped,
  and the window wraps that region in an `MTLBuffer` without a copy. When the
  row stride is not aligned, or `GAWPORT_NO_MMAP` is set, it falls back to
  uploading the protobuf payload.
- `GawportInput` turns mouse and keyboard into touches and keys, with or without a
  keymap; `DisplayGeometry` in `GawportCore` maps both to the guest's panel.
- `gawport` and `GawportApp` share `GawportCore`, so the GUI picks up devices the
  CLI starts or stops.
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

Android is a trademark of Google LLC. Gawport isn't made or endorsed by Google.
