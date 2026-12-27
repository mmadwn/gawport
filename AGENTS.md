# gawport

Android emulator for macOS: a Swift + Metal client that streams frames from Google's Android
Emulator (qemu + gfxstream) over gRPC. Public repo.

## What

- `GawportApp` — the app. `AppModel` holds what the main window shows and runs every operation, tracked
  per instance; the views are SwiftUI. A player is AppKit: `PlayerWindow` (connection, window shape by
  `PlayerLayout`), `PlayerView` (the picture and the bar under it), `PlayerSurface` (the picture with
  `Keycaps` and `KeymapEditor` over it), `PlayerChrome` (the bar), `FrameRenderer` (Metal). It is a
  library, so that tests can open its windows; `GawportMain` starts it.
  `Brand.swift` holds every colour, type style and measure of the brand; `Port` and `DeviceFrame` are its
  parts. Screens use those names, never a value of their own. Every device that a screen draws is built as
  `DeviceShape` says. The icon is a G, not one of them.
- `gawport` — CLI over the same core. Unknown or malformed arguments are errors.
- `GawportGallery` — pictures of every screen, with sample data. Not shipped.
- `GawportCore` — instances, AVD config, engine choice and lifecycle, adb, display geometry.
- `GawportInput` — keymap, and `PlayerInput`: mouse and keyboard to touches and keys, without AppKit.
- `GawportGRPC` — emulator-controller client: frame stream (shared memory), input, clipboard.

## Stack

Swift 6.2, language mode 6, warnings are errors · SwiftPM · SwiftUI + AppKit · Metal · grpc-swift
1.24.2 · swift-protobuf 1.28.2 · macOS 13+.

The engine is the user's own SDK emulator, 37.2.12 or later; it is never bundled (SDK license 3.4).
Setup downloads the one in `SdkPackage.testedEngine`. It moves together with
`EngineBinary.testedVersion`, after a new engine was seen working in the app.

## Commands

```bash
./scripts/make-app.sh       # swift build release + assemble build/Gawport.app (ad-hoc signed)
swift build                 # compile only
swift run GawportTests      # unit checks (no XCTest: CLT-only machines)
swift run GawportGallery <folder> [scene …]  # every screen as PNG: light, dark, English, Indonesian; no display needed.
                            # GALLERY_STRONG=1: with Increase Contrast
swift scripts/make-icon.swift  # draws the app icon, the site's copies and its og.jpg
./scripts/check.sh          # the merge gate; CI runs the same script
./scripts/make-guest-helper.sh   # after a change to Helper.java: needs the Android SDK, commit the result
./scripts/make-gawport-home.sh   # after a change in tools/gawport-home: the same
./scripts/make-dmg.sh       # gate, then the disk image; releases stay drafts until the owner says so
python3 -m http.server -d site 8080   # the download page; a push to main that touches site/ publishes it
swift build -c release --product GawportApp
```

`GawportTests` starts itself again in a throwaway home (`TestHome`), and the first test proves that no path
leads out of it. Preferences do not follow a home, only the name of a program: a copy of the app that is tried
out in a throwaway home needs another `CFBundleIdentifier` and a new signature, or it writes the places of its
windows into the preferences of the real one. `Sandbox` runs `gawport` against a stand-in engine in a home of
its own, so fixes in the core get a check there. `WindowTests` opens real player windows without showing them.
Tests wait for a thing with `wait`, not for a time: a busy Mac needs ten seconds for what usually takes a
tenth of one. One that needs `DispatchQueue.main.async` has to be `async` itself: a run loop inside of a test does
not get to it. A change to a screen gets a look at its pictures from `GawportGallery`; a new state of a screen
gets a scene. A popover only exists on a screen, so the windows of those scenes stand behind the desktop for a
moment. What a player shows still has to be seen in the running app.

## Rules that cost

- **The gRPC port needs `-grpc-use-token`.** Without it the emulator listens on every interface and
  anyone on the network can see and control the guest.
- **Only `snapshots/default_boot` is Gawport's to delete.** Every other snapshot was named by the user.
- **A run has only saved when its log says `Saving snapshot 'default_boot' took`.** If Android ran and that
  line is missing, the state is dropped and the next boot is a cold one. So it is when `Wait for emulator`
  comes after that line and not before it: Android was switched off from inside, and nothing wakes it.
  The engine writes the line also when it refused to save, as with a Vulkan app open: `Engine.refusals` has its
  words for that. `Engine.stateLeft` decides, from the log alone.
- **Trust a PID only through `EngineProcess`.** Stored PIDs outlive a restart of the Mac.
- **adb and engine calls block.** Run them through `offMain { }`, never on the main actor or in a
  plain `Task`.
- **The stream is the panel as mounted**, so a landscape app arrives sideways. `DisplayGeometry` is
  the only place that turns it; drawing and touch both use it.
- **Mmap stream:** a texture can only view rows that are multiples of 16 bytes; `streamSize` keeps
  widths a multiple of 4 pixels.
- **120 FPS needs two settings:** `hw.lcd.vsync` and `cmd game set --fps` per game (Android 15+).
- **Never send typed text through the gRPC `text` field:** the engine leaves a key stuck down after
  a shifted digit. Send key codes.
- **An AVD's `.ini` needs `target=android-<release>`.** Without it the emulator silently runs the
  guest without virtualization. `Engine.writeIni` is the only writer.
- **People read "device", never "instance"** (Indonesian: "gawai"). It is started and stopped, not booted,
  "36.1" is "Android 16", and the window that shows it is "the device's window". That holds for the app,
  the CLI's texts, the README and the site. The commands of the CLI and the code keep their names. The
  engine is "Android Emulator"; ports, packages and file names stay in details and in the CLI.
- **Gawport itself makes one request, `Updates.request`,** and it says nothing about the person or the Mac.
  README, site and `OPENING.txt` promise that, so a second one needs them changed first. What comes back is
  foreign: text only, and every address is made from the parsed version. Gawport never downloads or replaces
  itself. A release therefore needs the tag `v1.2.3`, the file `Gawport.dmg`, and notes that begin with a
  paragraph and have their points under “What is new” and “What is fixed”.
- **Every text people see goes through `tr` or a SwiftUI literal** and has an entry in
  `Resources/id.lproj`; `testTranslations` fails otherwise.
- **Everything in the bar of a device's window is in the menu Controls too.** Keys pressed in that window
  belong to Android, so the menu is the way there without a pointer. `spoken` in the tests reads what
  VoiceOver finds.
- **Open apps with `am start`, not with `monkey`:** that one turns a rotated device upright.
- **Only an engine that says what becomes of its state was closed.** One that is gone without that has failed
  (`engineExited` before Android was up, `died` after), and people are told.
- **The engine only makes a device's disk with 1.2 times its storage free,** once, at the first start, although the
  file then grows as it fills. So `DataDisk` makes it, the same as the engine's: `mkfs.ext4` and `qemu-img` of the
  engine, and qcow2, because a plain file takes all of its size once it comes back from a backup. Only for
  `EngineBinary.testedVersion` and images with `data/empty_data_disk` (Android 35 and later); all else goes the old
  way. With a new tested engine, compare a disk of its own with one of ours (`tune2fs -l`, `df /data`, a first start
  on a disk image of 12 GB). README, site and `OPENING.txt` promise 13 GB: 3.9 GB for engine and Android, 8 GB in
  `Room.forFirstDevice`, 1 GB to spare. Every start needs 2 GB. It counts the plain free blocks (`f_bavail`), not what macOS
  could clear away. `Room` is the only place that knows this; `GAWPORT_FREE_SPACE` (bytes) stands in for the disk.
  `LowSpace` tells below 10 GB, once for each start, and holds nothing up.
- **The guest helper uses calls that Android hides**, and a new Android may close them. Whatever it
  does needs a fallback and a line in the instance's log, and must not hold up a boot. Without the
  app bundle, `GAWPORT_GUEST_HELPER=Resources/guest-helper.dex` says where it is. The gate compares
  `Helper.java` with the hash that `make-guest-helper.sh` left next to the built file.
- **Our wallpaper, our home screen and the short list of apps only go on a new device by themselves:**
  `Engine.create` sets `hasWallpaper` and `hasHome` to false, and only false is acted on. On all others somebody
  has to ask for them. Until they are there (`settledAt`, or a minute) no window and no picture shows the device.
- **`GuestHome.unneeded` holds only apps that no other app relies on.** Before one is added, look who answers
  its intents without it (`cmd package query-activities`), and `AppList.java` gets it too. Google's launcher is never one: it shows the recent apps.
- **Gawport Home keeps nothing.** Each build has a new signature, so Gawport replaces it by uninstalling it, when
  its SHA-256 differs from the bundled one. `hasHome` is false meanwhile, so a start repairs what broke halfway. Without `directBootAware` on its activity, Android starts with
  Google's home screen for some seconds. It draws the time on the light of `Wallpaper.swift`, so `LIGHT` and the
  lengths in `Desk.java` follow that file, and `HomeScreen.swift` follows `Desk.java`.
- **Nothing that loses a state happens on one click.** Force Stop, and a new start of a device whose engine
  still runs, go through `Confirmation`.
- **One accent.** What macOS would colour with the system's accent takes `Color.action`, and the sidebar draws
  its own selection. `.tint` on a whole view also colours its plain buttons, so tint single controls.
- **Nothing of Google's goes into the bundle or the DMG.** `SdkInstaller` downloads it on the user's
  Mac after they accept the terms.
- **Don't hand-edit `Sources/GawportGRPC/Generated/`.** Regenerate from `emulator_controller.proto` with
  protoc plugins that match the pinned grpc-swift / swift-protobuf versions.
- Public repo: no personal paths, emails, hosts, or credentials.
- **A game's ready-made controls are the file `Resources/controls/<package>.json`,** and adding one is adding a
  file, once it was played with in the window. `aspect` is the shape it was measured on, and
  `isCentered` says that the game keeps its controls around the middle of a wide screen: compare 20:9, 16:9 and
  16:10. Without `aspect`, positions are plain fractions.
  Controls that people made are never replaced: a kept file follows ours only while it says `isGawports`, and
  `Keymap.save` alone decides that. Labels are looked up in `id.lproj`. Without the app bundle,
  `GAWPORT_CONTROLS=Resources/controls` says where they are.
- **`"usesAngle": true` in a game's file draws it with ANGLE,** for a game that the image's own OpenGL breaks; without
  controls of ours it has `"controls": []`. `OtherGraphics` writes that into the lists of Android's developer options,
  once per device and before the game is there, because it may come from the Play Store. Never for a whole device:
  while anything draws with Vulkan the engine saves no state.

State on disk: `~/Library/Application Support/Gawport/` (`instances.json`, keymaps, `apps/` with the
names and icons of each instance's apps, `pictures/` with its last screen), logs in `~/Library/Logs/Gawport/`.

## Docs map

| Path | What |
|---|---|
| `docs/PERFORMANCE.md` | stream/GPU ceiling measurements, offscreen harness, tuning knobs |
| `tools/guest-helper/` | our program for the guest: sets the wallpaper, reads names and icons of apps |
| `tools/gawport-home/` | the home screen of a device, an Android app |
| `tools/engine-fork/` | the retired fork: patches and build scripts, not needed to use Gawport |
| `tools/gpu-offbench/` | offscreen GPU benchmark used for the ceiling numbers |
