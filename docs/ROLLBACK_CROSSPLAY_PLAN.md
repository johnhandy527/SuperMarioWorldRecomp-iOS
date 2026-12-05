# Windows + iOS Rollback Co-op Plan

Status: static snapshot/digest integration verified; runtime rollback and cross-platform gameplay remain untested. No rollback gameplay support is claimed by this document.

## Goal

Support two-player simultaneous Mario + Luigi online co-op between Windows and iOS clients using deterministic rollback netcode.

## Current evidence

- `title.json` declares `players: 2` and `netplay: true`.
- The desktop entry point configures a two-player host and the lobby client with `max_players=2`.
- Native co-op already has versioned, checksummed serializers for both `CoopSession` (`coop_state.c`) and the larger `CoopMachine` (`coop_machine.c`). The machine format covers actors, guest images, entities, focus/camera state, mount data, Yoshi sources, fireballs, stored mounts and placed eggs.
- `coop_runtime.c` appends the native machine state through `SmwCoopSaveExtra` / `SmwCoopLoadExtra` and stages/preflights restores through `SmwCoopSnapshotPreflight`.
- The SNES framework's current `snesrecomp_enable_recomp_net(target)` helper also links the rollback engine and rollback host automatically for netplay titles; runtime `SNES_NET_MODE=rollback` selects rollback (delay-sync remains the default).
- Framework rollback documentation explicitly says the SNES path is not yet verified by a two-machine live soak.
- The existence of the desktop host and rollback framework does not establish that an iOS application target or cross-OS match is already supported.

### Snapshot/digest integration — verified by source inspection

The game/framework callback chain is present in the branch and pinned submodule revision:

- Game submodule gitlink: `snesrecomp` at `635c5581204c82a959c193128c61ab6024c59338`.
- `src/smw_cpu_infra.c` defines `kSmwGameInfo` and wires `SmwStateSaveExtra`, `SmwStateLoadExtra`, `SmwOnStateLoaded`, `SmwStatePreflight`, and the co-op snapshot identity/allowed guards to the corresponding `RtlGameInfo` fields.
- In co-op mode, `SmwStateSaveExtra` writes the co-op marker, renderer state, frame-driver/execution state, then calls `SmwCoopSaveExtra`. That function serializes the `CoopMachine` and appends its length plus the `CNRE` footer. The non-co-op branch writes the foreign-controller chunk instead.
- Restore preflight runs before the framework mutates the live snapshot state. `SmwStatePreflight` validates the title envelope and delegates to `SmwCoopSnapshotPreflight`, which checks the co-op trailer/layout and deserializes into the separate `staged` machine. `SmwStateLoadExtra` calls `SmwCoopLoadExtra`, which consumes the staged payload bytes; the framework then calls `SmwOnStateLoaded`, which calls `SmwCoopStateLoaded` to swap the staged machine into the live machine. This confirms the staged restore completion hook is wired.
- In the pinned framework, `RtlRollbackSaveToMemory` calls `RtlSaveSnapshotToMemory`; that function invokes `RtlGameInfo.state_save_extra`. Rollback snapshot deserialization calls `RtlRollbackLoadFromMemory`, which uses the ordinary snapshot loader and therefore the title preflight/load/on-loaded hooks.
- `RtlNetplaySnapshotHashedBytes` subtracts only the trailing `RtlRollbackResidue`. The game-specific extra payload is inside the guest snapshot portion, before the execution-length and residue trailer, so the co-op machine bytes are included in the snapshot digest domain. **Do not add a second co-op digest contribution** unless a future framework change removes title extras from that domain.
- The pinned `cmake/SnesGame.cmake` reads `netplay` from title metadata and calls `snesrecomp_enable_recomp_net(target)` when it is true. The pinned helper calls `snesrecomp_enable_rollback(target)`; the runtime mode still follows the pinned framework's `SNES_NET_MODE` policy.

This is a static source audit only. It does not prove that a live two-peer match enters rollback, that all co-op fields are deterministic, or that restore/resimulation converges. The framework's rollback documentation still marks the SNES path as unsoaked.

### Automated test additions — committed, execution pending

- `test/coop/session_test.c` already exercised the machine serializer's save/load/save byte equality and malformed-payload rejection. It now also runs two independently initialized two-player co-op machines through the same 240-tick deterministic state evolution, computes a stable FNV-1a digest over the canonical `coop_machine_save` byte stream, checks matching digests, corrupts one peer's state to require a digest change, restores the saved snapshot, and checks exact digest convergence again.
- `tools/test_coop_deterministic_processes.py` launches two independent copies of the native co-op test executable concurrently and compares their emitted snapshot digests.
- `.github/workflows/native-coop.yml` now has a Windows job that compiles/runs the native snapshot tests with MinGW and runs the concurrent two-process digest comparison. The workflow is scoped to this feature branch as well as the existing branches.
- **Scope boundary:** this Windows process-pair test is a deterministic serializer/simulation test, not a live UDP rollback-netplay soak. The framework's `tools/rb_loopback.sh` is the real rollback soak harness, but it requires a built game executable, two runnable game instances, and its POSIX signal/drain behavior. This environment has no Windows runner or local GitHub network access, and no game binary/ROM test fixture is available here. No two-process Windows rollback session has been run, and no CI run was visible after the workflow commit at the time of this update.

## Workstreams

### 1. Establish a reproducible baseline

- Pin and record the exact game and framework revisions, including submodules.
- Build and run the existing two-player co-op path on Windows before changing it.
- Build the framework rollback-enabled target and verify that the rollback admit path is actually selected at runtime.
- Keep delay-sync as the default and preserve it as a fallback.

### 2. Audit rollback state coverage for native co-op

The machine-level serializer already exists; do not duplicate it. Audit its coverage and its integration into the rollback host.

- `CoopSession`: players, frame/tick counters, camera, events, actions, outcome and flags.
- `CoopMachine`: actors, entity registry and next-entity ID, focus state, Yoshi sources, placed eggs, mount/fireball state, level identity and additional mutable fields.
- Guest RAM/WRAM and emulator state already covered by the framework snapshot.
- Runtime state outside the machine object, including `enabled`, selected roster, disconnect/freeze state, staged restore bookkeeping, and any game-mode/input-adapter state. Determine which is deterministic simulation state and which is host/session state; do not blindly serialize wall-clock or presentation state.

For every field, classify it as deterministic simulation state, derived/rebuildable state, or host/presentation state. Every deterministic field must be restored and included in the peer state digest. Presentation-only state must not influence simulation.

Specific integration questions to resolve:

- **Verified on the pinned revisions:** `src/smw_cpu_infra.c` wires the title save/load/preflight/on-loaded callbacks; the framework rollback snapshot calls the save callback and its restore path calls preflight, load, then on-loaded. `RtlNetplaySnapshotHashedBytes` removes only the trailing rollback residue, so the title extra payload is included in the hashed snapshot bytes. Do not add a duplicate digest contribution.
- Does resimulation invoke `SmwCoopStateLoaded` after staged extra-state restoration, and are all staged fields consumed consistently?
- Are all visual buffers strictly presentation-only? They are currently serialized; decide whether they should be restored but excluded from the digest, or rebuilt deterministically.
- Are host-side effects (SRAM queueing, lobby/disconnect transitions, UI, audio and irreversible actions) suppressed or deferred during resimulation?

### 3. Integrate the shared rollback engine

- Reuse the framework `snes_netplay_rb` facade and `recomp-net` episode driver; do not create a second rollback scheduler.
- Capture snapshots at the documented pre-tick boundary.
- Restore the complete guest + co-op simulation state before replay.
- Ensure resimulation does not render frames, play duplicate audio, write SRAM, emit irreversible UI effects, or advance wall-clock timers.
- Make input-seat assignment explicit and stable: seat 0 = Mario, seat 1 = Luigi, independent of which peer hosts the lobby.
- Hash the deterministic co-op state with a stable byte order and explicit versioning.

### 4. Windows + iOS transport and session compatibility

- Confirm the framework's transport implementation and dependencies build for both Windows and the selected iOS toolchain.
- Use the same protocol, game/content identity, simulation rate, pad mapping, co-op rules, and snapshot schema on both platforms.
- Keep peer-to-peer transport where reachable and provide a relay/TURN path for restrictive NATs.
- Reject incompatible builds/mod sets before gameplay; never silently continue after a deterministic state fork.

### 5. iOS application integration

- Identify or add a supported iOS host target; the existing desktop `src/main.c` is not proof of iOS support.
- Integrate iOS lifecycle, audio, controller/touch input, network permissions and suspend/resume behavior.
- Ensure app backgrounding pauses or cleanly disconnects a session rather than letting simulation time drift.
- Package and sign an IPA only after the iOS target builds and cross-platform tests pass.

## Required test gates

1. **State round-trip:** save, mutate, restore, and byte/hash-compare all deterministic co-op state, including the complete machine serializer. Native machine round-trip coverage exists; digest convergence coverage is now added but awaits CI execution.
2. **Determinism:** identical input streams on two independent processes produce identical per-tick state digests. A native two-process canonical snapshot-digest check is added; it is not a substitute for the live rollback netplay test.
3. **Rollback unit test:** inject a late remote input and verify rollback/replay converges to the no-loss reference run.
4. **Windows loopback:** two Windows processes, first with prediction disabled, then with controlled packet loss/jitter.
5. **Cross-platform:** Windows ↔ iOS with identical content/build identity; test both player-seat orderings.
6. **Soak:** sustained play through level transitions, deaths, mounts, held objects, checkpoint/restart and goal completion.
7. **Presentation/audio:** no duplicate sound, repeated irreversible effects, SRAM writes during resimulation, or visible intermediate rollback frames.

## Initial implementation order

1. Verify the game's extra-state callbacks are wired to the rollback snapshot path in the exact pinned build; the framework path already serializes and hashes title extra state.
2. Add or extend tests for machine snapshot round-trip, restore staging and deterministic digest coverage.
3. Prove deterministic replay on two Windows processes.
4. Exercise online rollback for the two-player co-op mode.
5. Port and validate the same host/protocol on iOS.
6. Run Windows ↔ iOS soak tests before publishing an IPA.

## Non-goals

- Replacing the existing co-op gameplay rules.
- Rewriting the shared rollback episode driver.
- Claiming iOS compatibility before an iOS build and device test exist.
- Claiming rollback is production-ready before the two-process and cross-platform soak gates pass.

### Native iOS host direction

The current branch has no Swift/Objective-C/Xcode host target. The selected approach is a native Swift/UIKit shell with a narrow Objective-C++ bridge around a platform-neutral C/C++ runtime API; the desktop-only `snesrecomp_desktop_main()` entry point is not itself an iOS host. See [`docs/IOS_NATIVE_HOST_PORT.md`](IOS_NATIVE_HOST_PORT.md) for the proposed ownership split, lifecycle contract, networking audit checklist, and iOS validation gates. This is an architecture baseline only; no iOS target or networking port has been implemented or built yet.
