# MuMu Player Pro flow audit (2026-12-13)

Static audit of `/Applications/MuMuPlayer Pro.app` to compare its launch/player
model with ours. REA inventory: 631 bundle entries, content digest
`7bd6c25b…`. Native providers (Ghidra/IDA/Hopper/Kuna) were not configured, so
this rests on bundle inventory, Mach-O metadata and literal strings, not
decompiled logic. No runtime capture of MuMu was performed.

## Architecture

Two processes plus a CLI, not one monolith:

| Piece | Role |
|---|---|
| `MuMuPlayer Pro` (manager) | account, player list, create/import, settings, updates, DLC, disk cleanup |
| `MuMu Android Device.app` (player shell) | owns qemu, renderer window, keymap, operation recorder, location, settings, launch progress/error |
| `mumu-cli` / `mumutool` | thin client to the running player (actions, settings, frame, input) |
| `qemu/` inside the player | qemu aarch64 softmmu dylibs + `qemu-img` |
| `tools/adb` | bundled adb used by the player |

The player shell hosts a local HTTP surface; the manager and CLI call it.
Evidence: `/api/player/*` endpoints, `%@/api/%@/` template, CLI grammar
`<action>=… <device>=… <setting>=… <cmd>=… <frame>=…`.

## Flow

1. Manager resolves a device (index-based: `<device>=0`, `all`).
2. Manager/CLI sends an action to the player: `install_apk`, `open_app`,
   `run_tool run_tool` (e.g. goBack), `input tap …`, `restart`, `terminate`,
   `open_console`, `window_size_changed`.
3. Player sets settings as JSON patches, e.g. `{"vmCpuCount":4}`,
   `{"resolutionWidthHeight":"2560x1440"}`, `{"fpsShowEnable":true}`; conflicts
   are reported with precedence (`<type>=phone` override).
4. Player boots qemu from a disk image (`gmad`), clones/imports images, and
   renders through its own Metal renderer (`NemuRenderer`).
5. Launch progress and failures are modelled as views:
   `NemuLaunchLoadingViewModel`, `NemuLaunchErrorView`,
   `ManagerLaunchErrorView`; boot milestones via `NemuBootTimingDelegate`.
6. State is exposed (`/api/player/state`, `.NemuStateKey`, `CrashState.json`);
   the manager polls it rather than inferring from processes.

## Nemu comparison

| Concern | MuMu | Nemu today |
|---|---|---|
| Lifecycle state | Player-owned state endpoint | GUI infers from pid + adb probe |
| Control surface | Local HTTP API used by manager and CLI | `nemuctl` store + direct adb/gRPC per call site |
| Boot progress | `NemuBootTimingDelegate` + loading view | Status string only |
| Launch failure | Dedicated error view with recovery | Status text; no structured recovery |
| Settings | JSON patch with conflict precedence | Flags/presets, written to `config.ini` |
| Window frame | Command per device | Automatic from stream aspect |
| Disk image | `gmad`, import/clone via `qemu-img` | AVD directory copy |
| Accounts/cloud | Required for device list/trial | Deliberately local-only; keep it that way |

## Gaps worth fixing (ordered)

1. **One lifecycle state machine**, owned by the engine wrapper and consumed by
   GUI, CLI and logs: `stopped → spawning → grpcReady → bootCompleted →
   firstFrame → ready → stopping → error`. Current state is derived ad hoc.
2. **Boot milestones and progress**: timestamp spawn, gRPC ready,
   `sys.boot_completed`, first frame; show them in the status area and logs.
3. **Structured launch errors**: classify (missing image, port in use, engine
   exit code, adb offline, timeout) with actions: retry, cold boot, open log.
4. **Single action handler** for install/open/input/terminate, shared by
   `nemuctl` and the GUI (today adb/gRPC calls are duplicated).
5. **Settings JSON patch** with validation and conflict reporting; keep the
   existing presets as named patches.
6. Optional: per-device window frame command and documented image import.

Items 1–3 are the "init still not perfect" part; they are local changes, no
account or cloud dependency.

## Status update (2026-12-13)

Gaps 1–5 are implemented:

1. Lifecycle state machine and milestones — `LifecycleStore` (spawn, gRPC,
   boot completed, first frame) consumed by the GUI and `nemuctl status`.
2. Boot progress in the status area, with durations from the same milestones.
3. Structured launch failures — `LaunchFailure` classifies port conflicts,
   spawn errors, engine exits and boot timeouts, with recovery hints.
4. Shared action handler — `Actions` serves install, launch, screenshot,
   key events, tap and display size for both the GUI and the CLI.
5. Settings patches — `InstancePreferences` validates and reads back
   `config.ini`; `SettingsRequest` applies a preset with explicit overrides and
   reports conflicts (`nemuctl config --preset … --width …`).

Gap 6 (per-device window frame command, documented image import) remains
optional and unimplemented.
