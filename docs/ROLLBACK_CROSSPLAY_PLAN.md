# Windows + iOS Rollback Co-op Plan

Status: planning / integration audit. No rollback gameplay support is claimed by this document.

## Goal

Support two-player simultaneous Mario + Luigi online co-op between Windows and iOS clients using deterministic rollback netcode.

## Current evidence

- `title.json` declares `players: 2` and `netplay: true`.
- The desktop entry point configures a two-player host and the lobby client with `max_players=2`.
- Native co-op has a separate session serializer in `src/mods/coop/coop_state.c` and a machine layer in `src/mods/coop/coop_machine.c`.
- The SNES framework documents an opt-in rollback host: `snesrecomp_enable_rollback(target)`, `SNESRECOMP_NET_ROLLBACK=ON`, and runtime `SNES_NET_MODE=rollback`.
- Framework rollback documentation explicitly says the SNES path is not yet verified by a two-machine live soak.
- The existence of the desktop host and rollback framework does not establish that an iOS application target or cross-OS match is already supported.

## Workstreams

### 1. Establish a reproducible baseline

- Pin and record the exact game and framework revisions, including submodules.
- Build and run the existing two-player co-op path on Windows before changing it.
- Build the framework rollback-enabled target and verify that the rollback admit path is actually selected at runtime.
- Keep delay-sync as the default and preserve it as a fallback.

### 2. Audit rollback state coverage for native co-op

Inventory every mutable field owned by the co-op runtime, including:

- `CoopSession`: players, frame/tick counters, camera, events, actions, outcome and flags.
- `CoopMachine`: actors, entity registry and next-entity ID, focus state, Yoshi sources, placed eggs, mount/fireball state, level identity and any additional mutable fields.
- Guest RAM/WRAM and emulator state already covered by the framework snapshot.

For each field, classify it as deterministic simulation state, derived/rebuildable state, or host/presentation state. Every deterministic field must be restored and included in the peer state digest. Presentation-only state must not influence simulation.

The existing `coop_session_save/load` implementation is not sufficient evidence that the entire machine is rollback-safe: the machine layer needs an explicit, versioned snapshot serializer and restore path, or a proven integration into the host snapshot.

### 3. Integrate the shared rollback engine

- Reuse the framework `snes_netplay_rb` facade and `recomp-net` episode driver; do not create a second rollback scheduler.
- Capture snapshots at the documented pre-tick boundary.
- Restore the complete guest + co-op simulation state before replay.
- Ensure resimulation does not render frames, play duplicate audio, write SRAM, emit irreversible UI effects, or advance wall-clock timers.
- Make input-seat assignment explicit and stable: seat 0 = Mario, seat 1 = Luigi, independent of which peer hosts the lobby.
- Hash the co-op state with a stable byte order and explicit versioning.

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

1. **State round-trip:** save, mutate, restore, and byte/hash-compare all deterministic co-op state.
2. **Determinism:** identical input streams on two independent processes produce identical per-tick state digests.
3. **Rollback unit test:** inject a late remote input and verify rollback/replay converges to the no-loss reference run.
4. **Windows loopback:** two Windows processes, first with prediction disabled, then with controlled packet loss/jitter.
5. **Cross-platform:** Windows ↔ iOS with identical content/build identity; test both player-seat orderings.
6. **Soak:** sustained play through level transitions, deaths, mounts, held objects, checkpoint/restart and goal completion.
7. **Presentation/audio:** no duplicate sound, repeated irreversible effects, SRAM writes during resimulation, or visible intermediate rollback frames.

## Initial implementation order

1. Complete the co-op mutable-state inventory and add a machine-level snapshot round-trip test.
2. Add the machine snapshot to the rollback save/load and digest contract.
3. Prove deterministic replay on two Windows processes.
4. Enable online rollback for the two-player co-op mode.
5. Port and validate the same host/protocol on iOS.
6. Run Windows ↔ iOS soak tests before publishing an IPA.

## Non-goals

- Replacing the existing co-op gameplay rules.
- Rewriting the shared rollback episode driver.
- Claiming iOS compatibility before an iOS build and device test exist.
- Claiming rollback is production-ready before the two-process and cross-platform soak gates pass.
