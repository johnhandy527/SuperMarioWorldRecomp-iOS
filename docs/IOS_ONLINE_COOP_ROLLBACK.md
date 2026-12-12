# iPadOS online co-op and rollback integration

Status: **implementation in progress**. The native iOS app source and lobby/netplay bridge exist in the game repository. This plan remains the acceptance checklist; no native iPadOS application build or runtime verification is claimed. The project build policy excludes macOS and Xcode.

## Repository findings

The game-side repository already has substantial pieces that should be reused:

- `title.json` declares `"netplay": true`.
- `src/main.c` already exposes two players, provides lobby options when
  `SNES_HAS_LOBBY_CLIENT` is compiled, and delegates the desktop lifecycle to
  `snesrecomp_desktop_main`.
- Native co-op is already a gameplay mod, with its own session, actors,
  machine state, input routing, and persistence namespace under
  `src/mods/coop/`.
- `CoopMachine` has explicit save/load support. The runtime exposes
  `SmwCoopSaveExtra`, `SmwCoopLoadExtra`, and
  `SmwCoopSnapshotPreflight`; these must be included in and verified against
  the rollback snapshot path, not assumed to be included merely because normal
  save states work.
- The pinned `snesrecomp` submodule contains the generic rollback host:
  `runner/src/netplay/snes_netplay_rb.*`. Its
  `docs/ROLLBACK.md` describes rollback as opt-in at build/runtime and keeps
  delay-sync as the fallback. The rollback facade already owns frame snapshots,
  input prediction, replay, state digests, and presentation/audio suppression
  during resimulation.

**Consequence:** do not add a second netcode protocol or a second rollback
engine to the game. The iOS host should adapt the existing host lifecycle to
Apple platforms and call the existing `snes_netplay_*` facade at the same
simulation boundaries.

## Non-negotiable engine boundary

Do not edit generated files under `src/gen/` or `src/gen-coop/`. Do not
change the recompiled game logic, the native co-op simulation policy, or the
desktop entry point to make an iOS build compile.

The iOS implementation belongs in a new `ios/` host target and small,
explicitly shared host-neutral helpers. Keep the existing desktop target and
its build/package path unchanged.

## Intended runtime sequence

For each simulation tick, the iOS host must preserve the same order as the
framework's established netplay contract:

1. Poll the network/lobby and call the netplay admit function.
2. If the tick is not admitted, do not run the guest simulation; continue
   presenting the last completed frame and service network events.
3. Capture local physical/touch input for the local seat and stage it for the
   admitted tick.
4. Run exactly one guest frame using the pads published by netplay.
5. Call the matching netplay finish-frame function.
6. Present the completed frame and submit audio only for the live timeline.

When rollback replays past ticks, do not sample UIKit/GameController input,
present intermediate frames, or play duplicate audio. Reuse the framework's
resimulation callbacks and audio/render suppression. The frame callback must
include every deterministic per-frame task the normal host performs; it must
not sleep, poll UI events, or present.

## Two-player seat mapping

- Host/local seat and remote seat are explicit session values; do not infer
  Mario/Luigi from which device happens to be connected.
- Keep the existing native co-op player/character assignment as the authority
  for the in-game roster. Network seat 0/1 maps to the selected co-op input
  seats only at the host input boundary.
- Touch controls and GameController input feed the same per-seat button state.
  Merge simultaneous controls before staging the frame; never write directly
  into guest WRAM from UIKit callbacks.
- Disconnect/reconnect, pause, app suspension, and rematch must use the
  framework's session lifecycle and the existing co-op reset path. Do not
  advance guest frames while the app is inactive or the peer is not admitted.

## Rollback correctness gates

Before enabling rollback for native co-op on iPadOS, add tests proving all of
the following:

1. `RtlRollbackSaveToMemory` includes the game-specific extra state written
   by `SmwCoopSaveExtra`, including the complete `CoopMachine` sidecar
   (actors, guests, entities, source/placed-egg registries, session counters,
   pending events/actions, camera/focus and host diagnostic flags).
2. Loading a snapshot restores that state transactionally through
   `SmwCoopSnapshotPreflight` / `SmwCoopLoadExtra`; a failed load leaves the
   live machine unchanged.
3. The rollback digest covers every deterministic field that can affect future
   simulation. Host-only state (audio device cursors, wall-clock time, UIKit
   state, renderer state) must not enter the digest.
4. A scripted replay test with two input streams produces identical per-tick
   digests after injected late inputs, including a rollback across a co-op
   event: pickup arbitration, death/recovery, mount ownership, room transition,
   and save-state boundaries.
5. Delay-sync mode remains unchanged and is still available as a diagnostic
   fallback. The iOS port must not silently enable rollback until these tests
   pass on the actual pinned submodule revision.

## Session recovery gate

A session must recover from a lost, reordered, or vanished peer without
advancing a frame while the peer is not admitted or leaving stale input in
the pipeline.

Build and run the framework harnesses on the pinned submodule revision:

```sh
cmake -S snesrecomp/lib/recomp-net -B build-net-tests \
  -DRNET_BUILD_EXAMPLES=OFF -DCMAKE_BUILD_TYPE=Release
cmake --build build-net-tests --target session_state_test state_replay_test
./build-net-tests/session_state_test
./build-net-tests/state_replay_test
```

`session_state_test` drops and reorders `STATE_` datagrams, loses chunks and
acks, and vanishes a seat until the host drops it from a transfer.
`state_replay_test` covers the `hard_resync` epoch reset. The gate passes when:

- the host drops the vanished seat and the transfer completes;
- the hard resync resets the simulation tick and both peers agree on the
  published inputs after the reset;
- no seat admits a frame while a state transfer is open.

This is a portable gate. It does not require a two-iPad run.

## iOS host work

Create a host target that reuses the shared runner and game sources while
replacing only the desktop-specific surface:

- Replace `snesrecomp_desktop_main` with a UIKit/Metal host lifecycle.
- Use a Metal-backed drawable for the existing renderer output; do not fork
  the SNES renderer.
- Run guest simulation on one owned emulation thread/queue. UIKit and
  GameController callbacks enqueue input changes; they never call guest code.
- Use a monotonic frame scheduler. Keep host pacing outside rollback replay.
- Connect audio through AVAudioSession/AudioUnit, keeping the device callback
  independent from guest state mutation.
- Pause guest advancement on scene deactivation and restore it on activation.
- Keep ROM/save data in the app container. Never add ROMs, generated ROM data,
  signing identities, or provisioning profiles to Git.

The lobby/ICE and LAN transports must be audited for iOS compatibility before
choosing the final transport. If the existing ICE stack uses unsupported
desktop dependencies, add a narrow transport adapter rather than changing the
wire protocol. Standard online rooms should not require local-network
discovery; if Bonjour/LAN discovery is added, include the corresponding local
network privacy usage description and service declarations.

## Build policy

The project intentionally has no macOS or Xcode build, archive, signing, or IPA workflow. Linux CI runs the portable C/C++ regression suite and netplay/rollback harnesses only. These checks do not compile or launch the UIKit/Metal application bundle. No stub build is accepted as proof of a playable ROM-backed game.

## Implementation order

1. Add the iOS host target and compile-only build with the existing game sources.
2. Verify normal offline gameplay and native local co-op before adding network UI.
3. Wire the iOS host into the existing lobby/netplay facade in delay-sync mode.
4. Pass the rollback correctness gates above; then expose rollback as a selectable
   session mode.
5. Add touchscreen/GameController input, lifecycle handling, and audio/render
   integration.
6. Keep native iPadOS source separate from portable Linux validation; never describe portable CI as a native app build.

## Six-gate separate-process networking verification

The required portable acceptance run is `python tools/test_net_impairment.py`. Its two-seat scenarios launch two independent child processes. Each process creates its own `RNetSession`, performs the framework LAN UDP session handshake, publishes its own seat-specific input samples, and runs the rollback driver against the peer. The test compares the peers' deterministic per-tick timelines and requires confirmed network progress and rollback resimulation. Delayed/jittered datagrams exercise late and reordered input correction. The workflow uploads the console summaries and per-process driver logs as `smw-netplay-process-validation`.

The six gates are:

1. **Real session establishment:** both independent peers must enter `RUNNING`; the test does not use the mocked UIKit lobby bridge.
2. **Bidirectional UDP exchange:** both peers publish seat-specific inputs, confirm network progress, and converge on the same per-tick state timeline.
3. **Delayed/reordered inputs:** `mixed-rtt60` and `incremental-rtt200` inject latency and jitter into real loopback UDP datagrams.
4. **Rollback/resynchronization:** both peers must report nonzero resimulation; packet-loss, hold/resume, vanished-seat and state-replay tests cover recovery paths.
5. **Deterministic state agreement:** the two-process driver compares each peer's per-tick deterministic digest timeline and fails on the first mismatch.
6. **Evidence:** CI retains the scenario console output and each process's own log files as a downloadable workflow artifact.

**Scope boundary:** this is the real shared RNet LAN/UDP transport and rollback driver running against a deterministic fixture engine. It is not a test of the iOS Network.framework TCP wrapper, UIKit lifecycle, or the generated ROM-backed SMW engine. Those remain separate platform/game integration checks and must not be claimed as proven by this portable harness.

## Multiplayer verification policy

A live two-device/two-iPad session is explicitly **not an acceptance gate**. Validate multiplayer with Host and Join running as separate operating-system processes on the same machine. The regression must exercise real Host/Join session setup and real UDP in both directions, not mocked bridge calls; inject delayed and reordered inputs; verify rollback/resynchronization; and compare deterministic state hashes after recovery. Preserve logs and test output as evidence.

This single-machine process test validates the networking/session contract without requiring physical-device pairing or a second device. It does not prove UIKit/Network.framework behavior on iPadOS, a native app build, or physical controller/audio/rendering behavior; report those separately as unverified unless independently tested. Do not remove the product's Host/Join or UDP gameplay functionality to satisfy this policy.

## Acceptance boundary

The native iOS app target and direct-IP networking adapter are now present.
The source calls the framework's existing LAN UDP session and rollback facade;
this is not yet a verified online session. Required remaining gates include ROM-backed game validation and the portable rollback harnesses. The no-Mac/no-Xcode project policy means the current CI does not produce a native app binary or IPA.
