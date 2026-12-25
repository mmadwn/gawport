# Performance notes

## Official emulator or fork (2026-12-23)

Official Android Emulator 37.3.10 against the fork (`tools/engine-fork`, 36.1
base). Same AVD (Android 16, 720x1600, 4 vCPU, 4 GB), cold boot, headless, load
average 4 to 9 on an M5 with 16 GB. FPS is what the Godot `3d/platformer` demo
logs every 2 s; the median of 40 s.

| | Official, KosmicKrisp | Official, MoltenVK | Fork, MoltenVK 1.4.3 |
|---|---|---|---|
| Cold boot of a settled AVD | 12 s | 11 s | 15 s |
| Godot 4.3, 1600x720 | 60 | 60 | 60 |
| Godot 4.3, 3840x2160 | 34 | 60 | 59 |
| Godot 4.7.2, 1600x720 | 60 | scene shaders fail | scene shaders fail |
| Godot 4.7.2, 3840x2160 | 39 | scene shaders fail | scene shaders fail |
| Landscape game in the stream | 720x1600, every pixel | 720x1600, every pixel | 720x324 (20%) |
| Stream | 60 FPS, p95 17.3 ms | 60 FPS, p95 18.1 ms | 60 FPS, p95 17.8 ms |

- **Default: the official emulator.** It is as fast as the fork, sends the full
  picture, and gets Google's fixes. The fork is retired.
- **Driver: KosmicKrisp**, the emulator's own default on macOS 26. It runs
  shaders that MoltenVK cannot compile (more than 16 samplers) and only falls
  behind far above game resolutions. `ANDROID_EMU_VK_SELECT_ICD=moltenvk` picks
  the other one; `ANDROID_EMU_VK_ICD` is overwritten by the emulator.
- The minimum is 37.2.12: earlier versions can crash, or stop sending frames,
  when they stream through shared memory on Apple silicon.
- While a Vulkan app is open, the emulator skips the quick boot save and deletes
  the old one, so the next boot is a cold one with the latest data on disk.
  Closed before the stop, it costs nothing (37.3.10, 2026-12-26).

## 120 FPS (2026-12-23)

Android 15 and later hold every *game* at 60 FPS by default
(`gameDefaultOverride=60` in SurfaceFlinger), whatever the display can do. Two
settings lift that; one alone does not:

| Godot 4.3 demo, 1600x720 | Guest FPS | Stream |
|---|---|---|
| 60 Hz display | 60 | 60 FPS, p95 17.3 ms |
| 120 Hz display (`hw.lcd.vsync=120`) | 60 | |
| 120 Hz display and `cmd game set --fps 120 <package>` | 115 to 120 | 120 FPS, p95 8.5 to 9 ms |

Gawport sets both: the refresh rate is a hardware setting, and the player gives
each app that comes to the front the matching override. Load average was 5 and
the window showed every pixel of the panel in the last row.

Everything below was measured on the fork.

## Streaming pipeline

- The engine streams either the composed display or a directly captured HWC
  layer (`GFXSTREAM_CAPTURE_LAYER`, on by default in `Engine.boot`).
- Direct capture is used only when the topmost full-screen layer is opaque;
  transparent windows (launcher) fall back to composed capture so the
  wallpaper and icons stay visible.
- Frames arrive display-oriented: the engine keeps the display aspect when
  sizing screenshots, and the player shows them as delivered (window aspect and
  touch mapping follow the frame dimensions).

## Minetest stutter tuning (guest)

Measured in-world (walking + camera rotation), 576x1280 gRPC stream, 60 Hz
display.

| Settings                    | fps   | p95       | p99       | jank |
|-----------------------------|-------|-----------|-----------|------|
| `vsync=true,  fps_max=60`   | 57–60 | 18–34 ms  | 18–38 ms  | 0–5% |
| `vsync=false, fps_max=60`   | 58–59 | 18–20 ms  | 34–37 ms  | 2–3% |
| `vsync=false, fps_max=65`   | 59–61 | 18–19 ms  | 18–21 ms  | 0%   |

Applied in the guest `minetest.conf`:

```
vsync = false
fps_max = 65
```

`vsync=false` removes `eglSwapBuffers -> dequeueBuffer` waits; a cap slightly
above the refresh rate keeps a frame ready at every vblank and removes the
periodic double frames.

Perfetto (fps65, 12 s walking): main-thread Running slices >16.67 ms = 0,
`waitForBufferRelease` = 0, SurfaceFlinger `present` max ≈ 11 ms.

## Composition modes

During heavy gameplay SurfaceFlinger uses client (GPU) composition: HWC sees a
single 720x1600 opaque layer, so direct layer capture has nothing extra to
select. Device-composition scenes (e.g. the death screen) expose the app layer
and stream at its natural aspect (576x259 for 1600x720).

## Reproduce

```sh
adb shell perfetto -o /data/misc/perfetto-traces/tune.pftrace -t 12s \
  sched gfx view am wm hal freq idle
GAWPORT_STREAM_STATS=1 build/Gawport.app/Contents/MacOS/GawportApp --player <name>
```

## Vulkan workload + two-instance soak (2026-12-12)

Host: M5, 16 GB, macOS 26.5.2; engine = this fork (36.1 base). Two instances booted at
once: `Test` (4 GB, 4 vCPU, display preset 1600x720) and `EngineTest` (4 GB, 4 vCPU).

Workloads:

- `Test`: SuperTuxKart 1.4 (F-Droid APK) in a story-mode race. STK's Android build is
  **GLES** (`dumpsys gfxinfo` reports `Pipeline=Skia (OpenGL)`), so this exercises the 3D
  game path, not guest Vulkan.
- `EngineTest`: a native arm64 Vulkan compute stress (`vkstress`, NDK, one 262144-wide
  dispatch × 8 per submit, device `Goldfish GFXStream (Apple M5)`, API 1.2.293). 256 KiB
  of storage-buffer traffic per dispatch, 900 s.

Results:

| Metric | Value |
|---|---|
| Vulkan stress | 255,705 submits / 2,045,640 dispatches over 900 s = **2,273 dispatch/s** sustained |
| Same stress, single instance (earlier) | 2,774 dispatch/s → **−18%** with a second instance + game load |
| Stream, Test | every 30 s sample served a frame (`gawport shot`), PNG 1.02 → 1.13 MB as the race animated |
| Stream, EngineTest | served a static 772 KB frame each sample |
| Engine processes | 0.64–0.88 CPU (ps); RSS swung 0.10–1.01 GB per engine (page cache/reclaim), no monotonic growth |
| Host swap | 8.4 GB used at the start of the window, 8.0 GB at the end (system-wide, not engine-only) |
| Crashes / fatals | none in either engine log |
| Shutdown | both reported `Not saving state` (Vulkan instance seen); the stored snapshot was **kept**, not deleted (`snapshot-skip-keep`) |

Limit: no downloadable Vulkan game APK was found for this image, so Vulkan here is a
sustained compute load (ALU + buffer traffic) rather than a fill-rate rendering game.

## Vulkan graphics fill stress (2026-12-12)

`tools/gpu-offbench/vkgfx` renders a full-screen triangle N times into an
offscreen 1024×1024 RGBA8 image in one render pass over the guest Vulkan stack
(`vulkan.ranchu.so` → gfxstream → MoltenVK), with a 64-FMA fragment shader and a
per-draw push constant. One pixel is read back afterwards; a non-zero value
proves the fragment shader ran.

| Draws per frame | Shaded pixels/s | Frames/s |
|---|---|---|
| 8 | 5.6 Gpix/s | 672 |
| 32 | 29–53 Gpix/s | 855–1591 |
| 256 | 298 Gpix/s | 1111 |
| 1024 | 415 Gpix/s | 387 |

Readback after a run: `px=10,13,17,255` (non-zero → shading happened).

Read this as an **upper bound on rasterization**, not a fill-rate figure:

- the count includes overdraw inside a single pass, and a tiled GPU keeps each
  tile on-chip until the pass ends (no DRAM write per draw);
- the shader is cheap, so this is not ALU-bound either;
- the same stack was suspiciously fast at high draw counts (throughput grows
  with draws/frame), which points at tile-level overdraw merging rather than
  raw pixel work;
- additive blending (to force ROP read-modify-write) returned an empty readback
  on this stack, so blending stays off.

For game-like fill behaviour use a real game (Minetest/STK measurements above);
vkgfx is for comparing stacks and spotting regressions, not for a hardware
number.

## Real Vulkan game: Godot 4.3 platformer (2026-12-12)

First real game-engine run over the guest Vulkan path, not a synthetic harness.

- Guest: Test (Android 36.1 arm64, 4 vCPU / 4 GB), 720x1600 @320 dpi,
  streamed landscape 1600x720.
- App: Godot **4.3-stable**, `godot-demo-projects` `3d/platformer` (branch 4.3),
  Forward Mobile renderer (Vulkan), debug export, arm64, 27 MB APK.
- Launch: `gawport install Test platformer43.apk`, `gawport launch Test
  org.godotengine.platformer3d`; FPS from an autoload printing
  `Engine.get_frames_per_second()` to logcat every 5 s.

Result:

```
I godot: Vulkan 1.2.293 - Forward Mobile - Using Device #0: Apple - Goldfish GFXStream (Apple M5)
I godot: FPS 60 draw_calls 180      (steady state, 13 samples)
```

- 59-61 FPS for a minute after warm-up (37-51 during the first ~40 s), 180 draw
  calls, vsync-capped; no Vulkan errors or mvk errors in logcat.
- Touch input works: a swipe moved and turned the character; two captures
  differ.
- Field of view, directional shadows, textures and lighting all render.

Godot **4.7.2** does not run the same project on this driver:

```
[mvk-error] program_source:295:680: error: 'sampler' attribute parameter is out of bounds:
            must be between 0 and 15
[mvk-error] VK_ERROR_INVALID_SHADER_NV: Fragment shader function could not be compiled
ERROR: Couldn't create Vulkan graphics pipelines (VkResult error -1000012000)
```

Metal caps inline samplers at 16 per stage; the device correctly reports
`maxPerStageDescriptorSamplers=16`, but the 4.7 Forward Mobile scene shader
binds 17. This is the upstream Godot regression tracked as godotengine/godot
#123421 (4.1-4.3 unaffected), not an engine bug: 4.3 runs, 4.7 fails on the
same device and driver.

Caveat: an open-source demo game, not a commercial title, and the 60 FPS
vsync cap hides headroom. The 4.7 result means a current Vulkan game that
keeps more than 16 samplers per stage will fail on MoltenVK regardless of the
emulator.

## Vulkan game headroom (2026-12-12)

Vsync cannot be disabled on this stack, so headroom was measured by pushing the
same run through larger display sizes with `adb shell wm size` and reading the
demo's FPS logger. Test instance (settled), Godot 4.3 demo, draw calls constant
at 179-181.

| Display | MPix | x baseline | FPS |
|---|---|---|---|
| 1024x576 | 0.59 | 0.51 | 60 |
| 1600x720 (baseline) | 1.15 | 1.00 | 60 |
| 1920x1080 | 2.07 | 1.80 | 60 |
| 2240x1260 | 2.82 | 2.45 | 60 |
| 2560x1440 | 3.69 | 3.20 | 60 |
| 3840x2160 | 8.29 | 7.20 | 60 |
| 4096x2304 | 9.44 | 8.20 | 50-57 |
| 4480x2520 | 11.29 | 9.80 | 53-55 |
| 5120x2880 | 14.75 | 12.80 | 51-52 |

- Pixel headroom: 60 FPS holds up to 3840x2160 (7.2x the baseline pixels); the
  break sits between 8.3 and 9.4 MPix. Beyond that the scene sits at ~52 FPS.
- No uncapped FPS exists to measure: the presenter offers FIFO only. Godot logs
  `V-Sync mode Disabled is not available. Falling back to V-Sync mode Enabled`
  (IMMEDIATE) and the same for Adaptive (MAILBOX); the host pins FIFO in
  gfxstream `SwapChainStateVk.cpp`. Resolution scaling is therefore the proxy
  for headroom, not a max-frame-rate number.
- A freshly created AVD measured 13 FPS at 1440p while first-boot Play services
  were still working; only settled instances give comparable numbers.

## Why uncapped FPS is not reachable (2026-12-12)

Superseded: 120 FPS works, see above. The 60 FPS seen here at 120 Hz was
Android's default for games. A rate above the display's stays out of reach.

Attempted to open a non-FIFO present mode end to end. Result: no effect,
because the host Metal presenter is not in the app's swapchain path.

- Patch: gfxstream host `VkDecoder` (the `vkCreateSwapchainKHR` case) overrode
  `presentMode` to IMMEDIATE behind `GAWPORT_VK_PRESENT_MODE`, with a FIFO retry
  when the driver rejected it. Built into `libgfxstream_backend.dylib`; the
  marker string was present in the binary.
- It never fired: `hardware/google/gfxstream/guest/vulkan_enc/func_table.cpp`
  has no `vkCreateSwapchainKHR` or `vkQueuePresentKHR` entry, so the guest
  implements swapchain/present itself in the guest WSI. Nothing reaches the
  host decoder, and FPS stayed at 60.
- Emulated display raised to 120 Hz (`hw.lcd.vsync=120`; SurfaceFlinger then
  reported `supportedRefreshRates [120]` and a 120 Hz active mode, and
  `settings put system peak_refresh_rate/min_refresh_rate 120` moved the
  display mode specs to 120/120) - the app still logged 60 FPS. The cap is
  Android frame pacing for the app, not the Metal layer.
- `hw.lcd.vsync=0` makes the guest never finish booting.
- The patch was reverted and the engine rebuilt; nothing from this experiment
  remains.

Consequence: the only headroom number this stack can produce is the
resolution-scaling curve above; a true uncapped frame rate would need a
guest-side change (WSI/frame-rate vote), not a host presenter change.

## Commercial Vulkan game: Brown Dust 2 (2026-12-13)

First commercial game on the guest Vulkan path.

- Installed from Play Store after signing in: `com.neowizgames.game.browndust2`
  v2.40.15 (Unity), arm64, ~264 MB.
- Unity itself reports the API: `I Unity: Graphics API: Vulkan`.
- Engine log confirms the host side:
  `Created VkInstance ... for application:BrownDust II engine:Unity` and
  `Created VkDevice ... ASTC emulation:off CPU decoding:off.`
- Title screen renders (3D character art, animated background), no
  `mvk-error` or gfxstream Vulkan error after launch (the only mvk lines in
  the log are older Godot 4.7 shader failures).
- Gameplay could not be reached: the client's `https://global.neowizplay.com/ping`
  request times out (10 s), so Start Game does not advance. Graphics init and
  rendering are unaffected; this is a server/network gate, not a renderer problem.
- No FPS number: SurfaceFlinger's per-layer latency query returns only the
  refresh period on this image, and the idle screen is frame-rate capped
  (`renderFrameRate 20.0`).

Also tried: Beach Buggy Racing 2 (`com.vectorunit.cobalt.googleplay`) is
OpenGL ES only on Android - its engine classes are `VuOgles*` and the session
logs gfxstream `GL2Encoder` calls - so it is not a Vulkan title. Sky: Children
of the Light is marked incompatible by Play for this device.

## Brown Dust 2: why gameplay does not start (2026-12-13)

The Vulkan path is fine; the client's intro gate is not.

- In-app ping succeeds: `GET https://global.neowizplay.com/ping` -> `Code: 200`,
  `Elapsed: 255 ms`. The other three ping hosts are then cancelled by the client.
- Host-side: `global.neowizplay.com`, `global.neonapi.com`, `acf.neonapi.com`
  and `www.neonapi.com` all answer `/ping` with 200. Guest TCP 443 to each
  connects (`nc` rc 0) and DNS resolves.
- Captured the client's traffic with the engine's `-tcpdump` (wifi disabled so
  the app used the captured cellular netdev). TLS SNI shows
  `bd2.pmang.cloud`, `loki.bd2.pmang.cloud`, `mt.bd2.pmang.cloud`,
  `browndust2.com/.kr/.net`, the `neonapi` hosts and normal OCSP/CRL traffic.
  Every IPv4 flow gets server packets back; no SYN blackhole.
- The client still logs `서버 정보 요청 타임아웃` (server-info request timeout)
  after 10.5 s and leaves Start Game disabled. No Vulkan or gfxstream error.
- Conclusion: the guest network path is not the problem; TCP/TLS to all game
  hosts works. The timeout happens after the HTTP exchange, which points at a
  server-side gate (region / device attestation) or an app-level wait that is
  not visible without TLS interception. Bypassing attestation was not attempted.

Side note: the guest has only `fec0::` IPv6, so a few Google IPv6 SYNs fail;
all game endpoints are IPv4.
