# iOS Port Audit

**Repository:** [johnhandy527/SuperMarioWorldRecomp-iOS](https://github.com/johnhandy527/SuperMarioWorldRecomp-iOS)  
**Audit branch:** `ios-port-audit`  
**Scope:** source/build inspection only; no iOS port implementation or ROM assets added.  
**Status:** initial static audit. Findings below are tied to the checked-in source; framework-submodule internals and device behavior still require validation.

## Executive summary

The game is currently composed as a title for the shared `snesrecomp` framework and delegates process/window lifecycle to its desktop host. The clearest integration point is `src/main.c`: it constructs a `SnesDesktopHostGame` and returns `snesrecomp_desktop_main(&game, argc, argv)`. The root `CMakeLists.txt` registers the title through `snesrecomp_add_game(... TIER2 ...)`; it does not define an iOS app, Xcode target, UIKit entry point, or iOS packaging step.

An iOS port therefore needs a host/platform integration in addition to a build-system target. The recommended first milestone is a single-player-capable iOS app that boots the game, displays frames, accepts touch input, plays audio, pauses/resumes safely, and persists SRAM. Keep online play/rollback out of that first milestone.

## Findings by area

### 1. Platform-specific code and application lifecycle

**Verified**
- `src/main.c` includes framework desktop headers: `desktop/host_main.h` and `desktop/config.h`.
- The game supplies desktop-host callbacks for machine readiness, reset/shutdown, frame preparation, raster hooks, drawing, viewport computation, and post-frame work.
- The entry point calls `snesrecomp_desktop_main`; the game does not own an iOS application lifecycle.
- `src/mods/coop/coop_runtime.c` has explicit Windows and POSIX timing branches (`windows.h` / `QueryPerformanceCounter` versus `clock_gettime(CLOCK_MONOTONIC)`).
- `src/mods/coop/coop_storage.c` uses SDL thread/synchronization APIs and SDL message-box APIs.

**iOS work**
- Add or adapt a framework host for iOS rather than trying to call the desktop entry point from UIKit.
- Define app foreground/background behavior, audio-session interruptions, suspend/resume, orientation/display sizing, and graceful shutdown.
- Audit every framework desktop dependency, not just the game sources. The `snesrecomp` and `recomp-ui` submodules are gitlinks and their contents are not part of the root repository's ordinary source tree; their exact iOS support must be checked at the pinned revisions.

### 2. Build system and dependencies

**Verified**
- Root `CMakeLists.txt` requires CMake 3.24 and enables C and C++.
- It includes `snesrecomp/cmake/SnesGame.cmake` and calls `snesrecomp_add_game(... TIER2 ...)`.
- The title source list includes the SMW runtime, renderer, SPC player, replay/diagnostic integration, native co-op modules, and Falcon/widescreen/MSU-1 mod modules.
- The root repository has submodules for `snesrecomp`, `recomp-ui`, `third_party/SMWDisX`, and `third_party/asar`.
- `build-requirements.txt` delegates to `tools/owner_ssb64/requirements-build.txt`; the README identifies the framework scripts `snesrecomp/tools/build_game.py` and `package_game.py` as the normal build/package route.
- The existing `.github/workflows/native-coop.yml` is a Linux portable-core/storage test workflow. It is not an iOS build.

**Verified against the exact `snesrecomp` gitlink revision `635c5581204c82a959c193128c61ab6024c59338`**
- `cmake/SnesGame.cmake` creates an executable for non-Android platforms, links the shared runner, calls `snesrecomp_target_sdl()`, and unconditionally calls `snesrecomp_target_desktop_host()`.
- `runner/runner.cmake` defines that desktop-host helper. It adds `runner/src/desktop/host_main.c`, desktop configuration, post-mortem support, and (unless the GLES2-only switch is selected) the desktop OpenGL presenter. Its only mobile-specific branch is `ANDROID`, which adds `android_host.c` and `android_present.c`; there is no iOS branch in this helper.
- The framework's `runner/src/desktop/host_main.h` exposes `SnesDesktopHostGame` and `snesrecomp_desktop_main()`. The game shim's current call to that entry point is therefore coupled to the desktop host contract.
- The game repository pins this exact framework revision as a gitlink. Files under `snesrecomp/` must be changed in a framework fork and the game repository's gitlink updated; adding ordinary files beneath that path in the game repository would not change the checked-out submodule.

**Still to verify on the actual iOS toolchain**
- Whether the pinned SDL3 release/configuration, renderer dependencies, and all transitive dependencies compile for arm64 iOS device and simulator.
- Whether the existing SDL presenter can be retained behind an iOS-specific host, or whether a Metal presenter is required.
- Whether the launcher, file/resource APIs, audio output, and controller APIs behave correctly in an iOS app bundle and sandbox.

**iOS work**
- Establish an explicit iOS CMake/Xcode configuration and target (or a framework-supported iOS app target).
- Build a minimal arm64 simulator/device configuration before enabling optional title features.
- Audit C/C++ compiler flags, Objective-C/Objective-C++ requirements, static-library linkage, bundle resources, and deployment target.
- Treat simulator and physical-device builds as separate validation gates.

### 3. SDL usage and rendering

**Verified**
- Game-owned co-op storage includes `desktop/sdl_compat.h` and uses `SDL_CreateMutex`, `SDL_CreateCond`, `SDL_CreateThread`, condition waits/signals, thread joins, and message boxes.
- The title provides a software-frame drawing callback (`draw_frame`) and viewport callbacks to the desktop host. The title renderer hooks are installed during machine readiness.
- The title declares shader support in its host-game descriptor, but this does not prove an iOS renderer or shader path exists.

**Not yet verified**
- The exact SDL major version/configuration selected by the pinned framework, and whether it is built for iOS in this revision.
- Whether the current desktop renderer uses an SDL renderer, OpenGL, Vulkan, or another backend in the framework host. The game callback alone does not establish the complete presentation path.

**iOS work**
- Confirm the framework's supported SDL/iOS backend and renderer path at the pinned submodule revision.
- Replace or adapt desktop message-box flows for iOS-native UI.
- Verify orientation, safe areas, Retina scaling, frame pacing, touch overlay compositing, and app lifecycle.
- Keep the existing renderer/game drawing contract if the framework can present it efficiently; avoid a renderer rewrite until the host path is understood.

### 4. Asset loading and packaging

**Verified**
- The README says the user selects the supported original Super Mario World image in the launcher. The ROM and ROM-derived data are explicitly not stored in this repository and are not licensed for redistribution.
- `src/main.c` supplies ROM identity metadata and a ROM-loaded callback. The optional IPS co-op build resolves `assets/patches/smw_coop.ips` through `snesrecomp_install_dir_path` and applies the patch in memory.
- The title manifest identifies preloaded mods and content helpers; the README describes Falcon and MSU-1 resources as user-selected mod resources.
- The code uses install-directory resolution for the optional IPS patch and stores mod/resource paths through framework provider APIs.

**iOS work**
- Preserve user-provided ROM selection/import; do not bundle a copyrighted ROM or extracted ROM data in the app or CI.
- Define a document-picker/import flow and a private app-container location for validated game data and mod resources.
- Confirm whether the launcher, mod provider, and install-directory APIs work inside an iOS bundle/sandbox. Bundle read-only resources and writable user data must be separated.
- Validate missing/corrupt ROM behavior, large file import, resource security-scoped URLs, and migration from prior app versions.

### 5. Input and touch controls

**Verified**
- The title currently delegates input collection and desktop device management to the framework host.
- `src/mods/coop/coop_runtime.c` maps co-op actor input seats to two host input bits (bits 30 and 31 in the frame input word) and reports disconnected/unassigned seats. Its comments explicitly describe the product host as having two input seats.
- The native co-op design supports separate player input assignments, but this does not itself provide an iPhone touch UI.

**iOS work**
- Add a touch controller overlay with responsive D-pad/analog region and configurable action buttons.
- Map touch state into the same normalized input bits used by the game, keeping input sampling on deterministic frame boundaries.
- Support external controllers through the iOS host and define behavior for controller connect/disconnect and touch/controller coexistence.
- Make controls scalable, repositionable, and accessible around notches/safe areas; add haptics only as an optional presentation feature.
- Begin with one local player. Add two-player local touch/controller assignment only after the single-player input path is stable.

### 6. Audio

**Verified**
- `src/main.c` supplies a `create_spc_player` callback and calls the Falcon presentation audio-ready hook after the shared host has created its APU mutex.
- `src/smw_spc_player.c` is now a minimal SPC-image loader; its own comments state that actual audio runs through the framework SPC core in `snesrecomp/runner/src/snes/apu.c`.
- The desktop host owns audio lifecycle and reports audio once per real frame according to comments in the game host callbacks.

**Not yet verified**
- The framework's exact iOS audio output backend, callback format, latency, and interruption behavior.

**iOS work**
- Reuse the framework audio mixer/output if it has a supported iOS backend.
- Integrate iOS audio-session activation, interruption, route changes, mute/silent-mode policy, and background suspension.
- Test latency, underruns, sample rate conversion, and repeated pause/resume. Do not move audio generation into UIKit callbacks.

### 7. Save paths and persistence

**Verified**
- The normal title SRAM path is `saves/save.srm`; the optional IPS co-op executable uses `saves/ips-coop/save.srm`.
- Native co-op uses separate relative roots: normal `saves`, co-op `saves/native-coop-v1`, and pending selection `saves/native-coop-menu` (with an IPS-co-op prefix in that build).
- `src/mods/coop/coop_storage.c` snapshots SRAM bytes and writes them asynchronously through `RtlWriteSramImage`; shutdown joins the worker and retries failed writes through an SDL message box.
- Save-root and SRAM path selection are framework APIs (`RtlSetSaveRoot`, `RtlSramFilePath`, `RtlEnsureSaveDir`).

**iOS work**
- Ensure relative save roots resolve inside the app's writable Application Support or Documents container, never the process working directory.
- Keep SRAM, save states, replay files, preferences, and imported ROM/mod resources in clearly separated directories.
- Replace blocking desktop retry dialogs with iOS-native error/retry UI while preserving the current no-silent-data-loss behavior.
- Test atomic writes, app termination during a write, low storage, migration, and backup policy.

## Rollback/netplay boundary

The title manifest has `"netplay": true`, and the framework has rollback-related APIs/documentation at its own revision, but this audit has not verified that the current SMW native co-op mode is wired to a complete rollback netplay session. `src/smw_replay.c` is a diagnostic replay recorder: it records selected RAM/CPU/APU/PPU observation parts and settings; that is not a complete rollback snapshot contract.

Do not treat replay recording, the native co-op simulation, or a manifest capability flag as proof of working online rollback. First establish an iOS host and deterministic local frame/input boundary. Then inspect the exact pinned framework rollback API and the title's state serialization, side effects, audio suppression, resimulation, and network-session integration. Require two-device soak tests before calling it supported.



See [IOS_IMPLEMENTATION_PLAN.md](../../docs/IOS_IMPLEMENTATION_PLAN.md) for the framework/game repository split, proposed host seam, and implementation acceptance gates.

## Recommended milestones

1. **Build/host reconnaissance:** run the included macOS environment probe; inspect pinned framework sources and dependency versions.
2. **Minimal iOS build:** produce an unsigned simulator/device build with optional mods disabled where possible. No ROM required for compile-only stages.
3. **Boot and presentation:** launch through an iOS host, import a user-owned ROM, render gameplay, and handle pause/resume.
4. **Input and audio:** add touch controls and validate external controllers/audio lifecycle.
5. **Persistence and packaging:** sandbox all writable paths, validate SRAM/save states, and package a development build.
6. **Feature parity:** enable optional mods and native co-op incrementally; test each subsystem on device.
7. **Netplay/rollback:** only after local gameplay is stable, integrate and soak-test rollback on two physical devices.

## Open questions for the next source pass

- Which exact SDL version and iOS backend does the pinned framework revision provide?
- Does the framework already contain an iOS host or SDL iOS application entry point?
- Which renderer backend is selected on iOS, and can the current title draw callback use it?
- Are launcher/mod-resource APIs compatible with iOS file import and sandbox paths?
- Which build options can disable Falcon, Lua, MSU-1, diagnostics, and netplay for a minimal iOS compile?
- What is the exact rollback facade/API at the pinned submodule commit, and is SMW co-op currently connected to it?

## ROM and CI safety

This repository must not add a ROM, extracted ROM assets, or secrets containing copyrighted game data. The probe below only inspects toolchain/submodule availability and repository source. It does not download a ROM, build/package a distributable app, sign, or upload an IPA.
