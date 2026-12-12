# iPadOS online co-op and rollback integration

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:040546d44ac79522cf0a2d81dd5cb5ab82cf0f802dda33ab5036412f026666ae -->

Status: **integration plan**. The iOS project contains a diagnostic UIKit host, not a playable game. A device build has not been verified.

<!-- /coderabbit-ai-generated:v1 -->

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
<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:46949ef7a81e58519403ee7bbd66f9f2c857c917a0a62a196e107e163ed29e63 -->

`state_replay_test` checks that stale transfer messages remain rejected after
`hard_resync`. It does not establish tick and input agreement after that reset;
that still needs a separate integration test. The gate passes when:

<!-- /coderabbit-ai-generated:v1 -->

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

## Free Apple ID signing

The iOS project should use Xcode automatic signing with a Personal Team:

- `CODE_SIGN_STYLE = Automatic`
- `CODE_SIGN_IDENTITY = Apple Development`
- `DEVELOPMENT_TEAM` is supplied locally in Xcode or an ignored local
  xcconfig; never commit a real Team ID.
- Use a unique bundle identifier. The checked-in example is deliberately a
  placeholder and must be changed before signing.
- Do not commit certificates, private keys, provisioning profiles, or
  `ExportOptions.plist` containing account-specific values.

Personal Team profiles expire after seven days. Rebuild/reinstall from Xcode
after expiry. Free Personal Team signing is for device development, not
TestFlight or App Store distribution.

## Implementation order

1. Add the iOS host target and compile-only build with the existing game sources.
2. Verify normal offline gameplay and native local co-op before adding network UI.
3. Wire the iOS host into the existing lobby/netplay facade in delay-sync mode.
4. Pass the rollback correctness gates above; then expose rollback as a selectable
   session mode.
5. Add touchscreen/GameController input, lifecycle handling, and audio/render
   integration.
6. Document Personal Team signing and produce a development IPA only after the
   device build and entitlement checks pass.

## Acceptance boundary

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:1fee181a7ba7ed870fa293324521ee55c1e0918754342501a0253fc22dc2dd1e -->

The diagnostic iOS app target does not run the game, produce a verified IPA, or demonstrate online play or rollback. The next milestones are game runtime integration and a rollback snapshot round-trip test for the native co-op sidecar.

<!-- /coderabbit-ai-generated:v1 -->
