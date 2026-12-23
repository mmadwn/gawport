# nemu-mac

Android emulator for macOS: a Swift + Metal client that streams frames from Google's Android
Emulator (qemu + gfxstream) over gRPC. Public repo.

## What

- `NemuApp` — AppKit GUI: instance list, create/delete (Trash + undo), boot/cold boot, snapshots,
  log viewer, logcat, APK install with progress/cancel, multi-instance.
- `nemuctl` — CLI over the same core: list/create/boot/stop, snapshots, `shot`, install/apps/launch.
- `NemuCore` — instances, AVD/AVD config, engine spawn/stop, paths.
- `NemuInput` — keymap model + persistence; the app layer owns the AppKit overlay.
- `NemuGRPC` — emulator-controller client: screenshot stream (mmap zero-copy), unary frames,
  touch/key/wheel, audio.

## Stack

Swift 6 (language mode 5) · SwiftPM · AppKit · Metal (CAMetalLayer, no-copy MTLBuffer view over the
emulator's mmap region) · grpc-swift 1.24.2 · swift-protobuf 1.28.2 · macOS 13+.

The engine is the user's own SDK emulator, 37.2.12 or later; it is never bundled (SDK license 3.4).

## Commands

```bash
./scripts/make-app.sh       # swift build release + assemble build/Nemu.app (ad-hoc signed)
swift build                 # compile only
swift run NemuTests         # unit checks (no XCTest: CLT-only machines)
./scripts/check.sh          # the merge gate; CI runs the same script
swift build -c release --product NemuApp
```

No test target: verify by building and driving the app/stream (`docs/PERFORMANCE.md` records the
harness and ceilings).

## Rules that cost

- **The gRPC port needs `-grpc-use-token`.** Without it the emulator listens on every interface and
  anyone on the network can see and control the guest.
- **Only `snapshots/default_boot` is Nemu's to delete.** Every other snapshot was named by the user.
- **Trust a PID only through `EngineProcess`.** Stored PIDs outlive a restart of the Mac.
- **The stream is the panel as mounted**, so a landscape app arrives sideways. `DisplayGeometry` is
  the only place that turns it; drawing and touch both use it.
- **Mmap stream:** a texture can only view rows that are multiples of 16 bytes; `streamSize` keeps
  widths a multiple of 4 pixels.
- **120 FPS needs two settings:** `hw.lcd.vsync` and `cmd game set --fps` per game (Android 15+).
- **Never send typed text through the gRPC `text` field:** the engine leaves a key stuck down after
  a shifted digit. Send key codes.
- **Keep the AVD `target=` rewrite in `Engine.create`.** `avdmanager` writes `target=android-0`,
  which makes the emulator silently fall back to TCG (software CPU) instead of HVF.
- **Don't hand-edit `Sources/NemuGRPC/Generated/`.** Regenerate from `emulator_controller.proto` with
  protoc plugins that match the pinned grpc-swift / swift-protobuf versions.
- Public repo: no personal paths, emails, hosts, or credentials.

State on disk: `~/Library/Application Support/Nemu/` (`instances.json`, keymaps), logs in
`~/Library/Logs/Nemu/`.

## Docs map

| Path | What |
|---|---|
| `docs/PERFORMANCE.md` | stream/GPU ceiling measurements, offscreen harness, tuning knobs |
| `tools/engine-fork/` | the retired fork: patches and build scripts, not needed to use Nemu |
| `tools/gpu-offbench/` | offscreen GPU benchmark used for the ceiling numbers |
