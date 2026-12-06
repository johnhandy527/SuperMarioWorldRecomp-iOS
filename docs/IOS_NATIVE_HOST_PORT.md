# iOS Native Host Port

Status: architecture proposal based on the feature branch source audit. No iOS target, Swift/Objective-C host, iOS build, or device test exists yet.

## Decision

Build a native UIKit application shell in Swift around the existing C/C++ game core. Keep the simulation, SNES state, co-op machine serializer, rollback snapshots, input frame format, and deterministic game rules in the shared C/C++ layer. Do not port the game loop or rollback scheduler to Swift.

The branch currently has a desktop-only entry point:
- `src/main.c` includes `desktop/host_main.h` and `desktop/config.h`.
- It constructs `SnesDesktopHostGame` and enters through `snesrecomp_desktop_main()`.
- The title target is assembled by the root `CMakeLists.txt` and `snesrecomp_add_game()`.
- The repository tree contains no `.xcodeproj`, `.xcworkspace`, Swift source, Objective-C source, or iOS target.

This means the first engineering task is to extract a platform-neutral game-runtime boundary from the desktop host contract. A Swift wrapper around the existing desktop `main()` would not be a valid iOS port: it would still inherit desktop windowing, event-loop, configuration, and process-lifecycle assumptions.

## Proposed target layout

```text
ios/
  SuperMarioWorld.xcodeproj/
  App/
    SMWApp.swift
    GameViewController.swift
    GameSessionController.swift
    NetworkPermissionState.swift
  Bridge/
    SMWCoreBridge.h
    SMWCoreBridge.mm
  Resources/
    Info.plist
    Assets.xcassets/
```

The CMake game target should remain the source of truth for game-core compilation. Add an iOS toolchain/build preset that produces an iOS-compatible static library (device arm64 and simulator arm64; simulator x86_64 only if the project still needs it). Link that library and the required shared runtime dependencies into the Xcode app target. Avoid maintaining a second handwritten list of game sources in the Xcode project.

The Objective-C++ bridge is the only Swift-facing boundary. It should expose an opaque session handle and a small C ABI for:
- create/destroy a game session;
- start/stop the simulation and render loop;
- deliver player 0/player 1 controller samples;
- deliver lifecycle pause/resume notifications;
- request an orderly network-session disconnect;
- surface structured startup/runtime errors.

Do not expose emulator structs, C++ classes, or rollback internals to Swift.

## Runtime ownership

| Concern | Owner |
|---|---|
| UIKit scene lifecycle, permissions UI, touch UI, controller discovery | Swift |
| Swift-to-C++ ownership and exception boundary | Objective-C++ bridge |
| Game initialization, SNES machine, co-op simulation and snapshots | Existing C/C++ core |
| Rollback episode driver, prediction, input exchange and state digests | Shared framework |
| Rendering surface and audio device integration | iOS host adapter, using the framework's supported SDL/renderer/audio path where possible |
| Session UI, invite/join presentation and connection status | Swift UI backed by framework session callbacks |

The iOS app must not implement a second rollback timeline. It must call the same framework session/rollback APIs and use the same game/content identity, input-seat mapping, simulation cadence, and snapshot format as Windows.

## Lifecycle contract

- On foreground: create or resume the host surface and audio route; only resume simulation after the network session and controller state are valid.
- On inactive/background: stop advancing simulation immediately. Either keep the session alive only if the framework explicitly supports suspended peers, or perform an orderly disconnect. Never let wall-clock background time become simulated frames.
- On audio interruption or route change: pause/reconfigure audio independently of deterministic simulation state.
- On termination: stop accepting input, disconnect, flush only permitted persistent state, then destroy the runtime.
- On reconnect: negotiate build/content identity and player seats again; do not silently resume an old prediction history.

## Networking audit required before implementation

The title source proves only that `title.json` opts into netplay and that the desktop host can configure a two-player lobby. It does not prove the pinned framework transport is iOS-buildable.

Before choosing a transport implementation, inspect the exact pinned `snesrecomp` submodule revision and classify every networking dependency:
1. socket creation, nonblocking I/O, polling, address resolution and close semantics;
2. thread creation, synchronization and wake-up behavior;
3. lobby/invite transport and any platform-specific discovery;
4. UDP packet sizing, MTU assumptions, retransmit/timeout behavior and endpoint migration;
5. relay/TURN support and any desktop-only dependency;
6. background/suspend behavior and reachability changes.

Prefer the existing transport unchanged if it compiles against Apple's BSD socket APIs and its thread/wakeup model is safe on iOS. If a platform adapter is needed, preserve the exact wire protocol and packet semantics. Network.framework can be considered as a transport adapter, but it must not change rollback scheduling or input/state protocol. Do not add a second custom UDP protocol.

## Build and validation gates

1. **Core boundary:** a small C ABI can create, tick, render, pause, resume and destroy the game without entering `snesrecomp_desktop_main()`.
2. **iOS compile:** build for iOS device and simulator with the same title sources and pinned framework revision.
3. **Host lifecycle:** test foreground/background, audio interruption, controller connect/disconnect, and orderly shutdown on a physical device.
4. **Network compatibility:** prove the iOS transport exchanges the same framework packets as Windows; test both seat orderings (Mario = seat 0, Luigi = seat 1).
5. **Rollback:** run identical deterministic input traces, then inject delayed/lost packets and verify rollback/replay convergence.
6. **Cross-platform soak:** Windows ↔ iOS through level transitions, deaths, mounts, checkpoint/restart and goal completion.
7. **Packaging:** create and sign an IPA only after device build, lifecycle, transport, and rollback gates pass.

## Immediate implementation sequence

1. Inspect the exact pinned framework revision for its host API, SDL/platform dependencies, netplay transport, and lifecycle hooks. The pinned gitlink recorded in the current cross-platform plan is `635c5581204c82a959c19312861ab6024c59338`; audit against that revision, not an unpinned framework main branch.
2. Define the smallest platform-neutral runtime/session API by extracting it from the existing desktop host implementation.
3. Add the Objective-C++ bridge and Swift UIKit lifecycle shell.
4. Add the iOS CMake toolchain and Xcode app target.
5. Port only platform-specific rendering/audio/input/network services that the exact pinned host cannot already provide.
6. Run the validation gates above.

## Explicit non-claims

This document is a design baseline, not an implementation or build result. It does not claim an iOS app target, Swift host, iOS networking port, IPA, or Windows-to-iOS rollback session exists.

## Framework revision verification (2026-12-05)

The title's `snesrecomp` gitlink is `635c5581204c82a959c19312861ab6024c59338` in
`RetroPortingToolKit/snesrecomp`. This exact commit is now resolvable through
the framework repository's GitHub commit API and its source files can be read
at that immutable revision. Do not substitute an unpinned `main` checkout.

### Findings at the exact pinned revision

- `runner/src/desktop/host_main.h` defines `SnesDesktopHostGame` and the
  `snesrecomp_desktop_main()` entry point used by this title. It is a desktop
  host contract, not a platform-neutral game-session API.
- `cmake/SnesGame.cmake` creates an Android shared library when
  `ANDROID` is true and otherwise creates an executable. The inspected
  helper does not define an iOS app target, UIKit entry point, or Swift bridge.
- `docs/ROLLBACK.md` documents the SNES rollback path as **landed, unsoaked**.
  It describes `snesrecomp_enable_rollback()`, `SNES_NET_MODE=rollback`,
  dense pre-tick snapshots, and the shared `recomp-net` episode driver.
  Delay-sync remains the default, and the documentation explicitly requires
  live soak testing before claiming production readiness.
- `runner/src/netplay/snes_netplay_rb.h` exposes a host-facing rollback
  facade. Its calls belong to the simulation host at frame boundaries; they
  must not be driven directly by Swift UI code.
- The framework source and rollback documentation are available at this exact
  gitlink, so the earlier "missing framework object" recovery blocker is
  resolved. The remaining iOS blocker is the absence of an iOS host/build
  target and the need to validate the transport and lifecycle on Apple devices.

These findings establish the framework API baseline, not an iOS implementation
or a successful build. Continue with the platform-neutral runtime boundary,
then the Objective-C++ bridge, Swift/UIKit shell, iOS toolchain and device tests.
