# SMW Native Co-op Rollback State Audit

Status: **source audit and coverage changes in progress**. This document distinguishes
what the pinned code serializes from what the rollback digest observes. It does not
claim that an online session or a physical-device test has been run.

## Snapshot path

The pinned `snesrecomp` rollback path calls `RtlRollbackSaveToMemory`, which
delegates to `RtlSaveSnapshotToMemory`. That function writes the SNES guest
snapshot and invokes `RtlGameInfo.state_save_extra`; SMW's
`SmwCoopSaveExtra` writes the canonical `CoopMachine` payload and its `CNRE`
length/footer. The rollback wrapper then appends execution-state length and
rollback pacing residue.

On restore, `RtlLoadSnapshotFromMemory` invokes SMW's
`snapshot_preflight` before loading guest bytes. Preflight decodes the co-op
payload into the separate `staged` machine and validates its WRAM references.
The normal state-load callback consumes the already-validated sidecar, and
`SmwCoopStateLoaded` swaps it into the live machine only after the guest load
succeeds. The `CoopMachine` decoder itself also decodes into a temporary
machine and replaces the destination only after complete validation.

## Deterministic state coverage

| State owner | Fields covered by the co-op sidecar |
|---|---|
| `CoopSession` | Primary player, tick rate, frame, lives/coins/score/dragon coins/bonus stars, checkpoint and level timer, outcome and frame-resolution flags, complete camera state, every player field, pending events and resolved actions |
| `CoopActor` | Player identity, input seat, complete native guest image, pending/visible body graphics, both fireball records and their graphics, stored mount identity and color |
| `CoopEntity` | Stable ID, kind/slot/type, owner/target/flags, mount-owned native bytes, pending/visible mount graphics |
| `CoopMachine` | Room and mode tracking, room-initialized flag, entity ID allocator and level, camera-focus continuity, mount/fireball initialization flags, entrance-prepared flag |
| Registries | Yoshi source coordinates/tile/use counts; placed-egg coordinates/load index/use count/live entity ID |
| Visual pieces | Position, dimensions, priority/math/slot, and all pixel data |
| Integrity/compatibility | Schema version, stock-ROM identity, guest ownership-layout fingerprint, payload CRC |

The serializer is version 8. Dynamic pointers, capacities and allocator bookkeeping
are intentionally not serialized: they are storage metadata, not simulation state.
The session serializer explicitly writes event/action contents rather than their
allocation capacity.

## Other co-op module state

The audit also checked module-scope state outside `CoopMachine`:

- `coop_simulation.c` execution-depth guards, `bound_actor`, contact-query
  selectors, per-frame damaged-entity arbitration, goal/room/scene requests,
  timer snapshots and contact scratch lists are scoped to one guest frame or
  one nested guest call. `SmwCoopSimulationBegin` resets per-frame selectors
  and request accumulators; `SmwCoopSimulationEnd` clears the frame-active
  marker; nested guards/pointers are unwound before the host frame returns.
  The source explicitly documents that snapshots occur at host frame
  boundaries with no guest adapter on the stack. These are not persistent
  rollback state.
- `contact_query_audits`, trace file handles and trace initialization flags
  are diagnostic-only and do not affect simulation decisions.
- `coop_presentation.c`'s static picture/palette buffers are rendering
  scratch, not gameplay ownership. `coop_storage.c`'s mutex, worker, queue
  and shutdown flags belong to asynchronous persistence, not frame simulation.
- `coop_runtime.c`'s `machine` is the serialized gameplay state.
  `selected_count` is session identity/configuration and is cross-checked
  against the decoded actor count during preflight. `enabled` is mod/build
  configuration. `choosing`, `files_chosen` and `disconnected` are lifecycle
  gates held stable by `SmwCoopRollbackReady`; the corresponding per-player
  `connected` values that affect simulation remain in the serialized session.
  `staged`, `staged_size` and `staged_consumed` are temporary load-transaction
  state, not part of the live simulation.

## Digest coverage

The framework's SNES digest already covers the CPU, WRAM/SNES tail registers,
APU simulation state, PPU, DMA and cartridge partitions. Its
`snes_state_digest_set_extra` hook is folded into the WRAM partition. Before this
change, the SMW game did not register that hook, so the native co-op sidecar could
be restored by rollback without contributing to the peer state digest.

This branch closes that gap:

- `coop_machine_digest` computes the digest from the exact bytes emitted by
  `coop_machine_save`, including schema/layout identity and every simulation
  field. It excludes the nested session CRC and outer machine CRC: these are
  integrity trailers, not simulation state, and folding an inner CRC into a
  second CRC can collapse the session prefix to a fixed residue. Snapshot
  coverage and co-op digest coverage therefore share one serializer without
  hashing derived checksum bytes.
- `SmwCoopInstallHooks` registers the co-op digest callback when rollback is
  compiled in. An active co-op machine contributes its canonical digest; an
  inactive co-op runtime contributes zero.
- The iOS rollback readiness check now requires a settled two-player co-op
  session: the file/menu selection must be complete, the menu must not be open,
  and the runtime must not be disconnected. These host lifecycle flags are not
  serialized or hashed; they are held stable by the admission gate. The
  deterministic per-player `connected` state remains inside `CoopSession`
  and is serialized/digested.

The framework intentionally excludes host presentation state such as the audio
output ring, renderer/window state and wall-clock scheduling from its digest.
Those are not simulation inputs and must not be added to the co-op sidecar digest.

## Transactional restoration tests

The portable co-op policy test now also checks that changes to session coins,
actor guest bytes and room metadata move the canonical digest, and that reverting
each mutation restores the original digest. This is included in the regular
native co-op test script.

The co-op snapshot-preflight test additionally exercises:

1. A valid `CoopMachine` save/load/save round trip.
2. A corrupt-CRC machine payload rejected by `coop_machine_load`, with the
   live machine's canonical serialized bytes unchanged.
3. A truncated machine payload rejected with the live machine unchanged.
4. Digest changes for session score, actor guest bytes and room state, and
   restoration of the original digest after each mutation is reverted.

The existing snapshot-preflight fixture continues to cover v9-to-v10 guest
compatibility, all truncation lengths, invalid guest versions, damaged magic/
length/CRC/schema data, invalid native mouth references, invalid WRAM offsets,
and rejection after an earlier successful preflight. It compares the live
machine before and after rejected preflights and checks that a rejected
preflight clears prior staged state.

## Deterministic replay and co-op scenarios

A second portable test executable, `test/coop/deterministic_replay_test.c`, is
now part of `tools/test_native_coop.py`. It drives the real `CoopSession` and
`CoopMachine` serialization/policy code through a deterministic two-player
frame script:

- Run an on-time authoritative input history to produce the reference digest.
- Run a predicted history with player 1's frame-20 input missing/neutral.
- Restore the frame-6 machine snapshot and replay with the corrected frame-20
  input; require the final canonical machine digest to equal the reference.
- Require the incorrect prediction to produce a different digest, so the test
  cannot pass without observing a real state divergence and correction.
- Exercise distinct character identities/input seats, simultaneous pickup
  arbitration, enemy contact/stomp arbitration, one-shot switch arbitration,
  checkpoint upgrades, reserve/power damage, mount detachment on death, death
  bubble/recovery, secret level clear, and restart into a subsequent room.
- Assert the resulting coins, score, checkpoint, life state and mount ownership.

This is a deterministic replay of the **portable co-op session/machine policy
layer**, not a replay of the complete generated SMW ROM frame driver or the
network transport. The harness uses a small deterministic frame adapter to
feed the real policy APIs; it does not claim to execute every native guest
routine or prove gameplay ability parity for each character.

## Generated-frame rollback callback wiring

The iOS rollback callback now uses the framework's registered replay hook and
the same SMW frame-admission wrapper as live iOS play. The path is:

`snes_netplay_rb` corrected pad rows -> `smw_ios_rollback_frame` ->
`SmwRunHostFrame` -> `RtlRunFrame` ->
`kSmwGameInfo.run_frame` (`RunOneFrameOfGame`) -> shared SMW simulation
bracket, followed by the same Falcon PPU preparation and
`SmwDrawPpuFrame` raster/IRQ/HDMA pass as live play.

Replay runs with PPU pixel requests disabled and skips replay-recorder
"rendered" notifications and the live-only stream tick. This avoids presenting
intermediate rollback frames while preserving the guest-visible raster work.
The live and replay paths share `smw_ios_complete_raster_frame`.



`SmwRunHostFrame` derives success from the title's `SmwFrameBegin` admission
flag. The pinned framework implementation returns `false` both for a rejected
frame and after normal completion, despite the host-engine wrapper's success
comment. The iOS title therefore does not use that wrapper for frame status;
this keeps the desktop engine untouched and prevents every completed iOS tick
from being mistaken for a stall.

`tools/test_ios_rollback_replay_contract.py` pins this production source
call-chain in CI, including the framework rollback callback dispatch. It is a
source-contract test, not a ROM-backed execution test: the portable delayed
input/digest test still exercises the co-op policy/machine layer, not the
generated SMW guest frame code. A ROM-backed run is still required to prove
that corrected inputs produce matching end-to-end generated-game digests.

## ROM-backed generated-game replay test

`tools/run_rom_rollback_replay_test.py` builds the normal generated SMW
executable with `SMW_ROM_ROLLBACK_REPLAY_TEST=1` and runs it against a local,
identity-matching ROM. The ROM is read from the caller's path, is not copied
into the repository, and the test runs in a disposable working directory so
it cannot touch the user's ordinary save files.

The test boots the actual `kSmwGameInfo` through
`snesrecomp_host_engine_boot`, installs the real SMW renderer/co-op hooks,
selects the native two-player machine, and advances the generated
`RunOneFrameOfGame` plus `SmwDrawPpuFrame` through the same iOS rollback
frame executor registered with netplay. It captures a framework rollback
snapshot before the delayed tick, runs the authoritative input for a
reference digest, restores and runs the predicted neutral input (which must
diverge), then restores again and replays the corrected input. CPU, WRAM,
APU, PPU, DMA, cartridge, and master digests must all match the reference.

Run locally after initializing submodules and installing the normal build
dependencies:

```sh
python tools/run_rom_rollback_replay_test.py --rom /absolute/path/to/your/authorized/smw.sfc --build-dir /tmp/smw-rom-rollback-build --cache /tmp/smw-rom-rollback-cache
```

The portable CI job checks that the harness remains wired to the generated
game and production callback, but cannot execute it because the ROM is
copyrighted game data and is intentionally not stored in the repository.
Until the local ROM-backed command is run successfully, this test is
implemented but its runtime result remains unverified.

## Remaining verification boundary

The changes are in draft PRs #11, #12 and #13, stacked in that order on
the rollback-state audit branch. Portable CI compiles/runs the policy/digest
tests and checks the generated-game harness wiring. The ROM-backed executable
is opt-in and must be built and run locally with an identity-matching ROM;
until that command passes, no successful end-to-end generated-game digest
comparison or two-peer rollback session is claimed. Physical-device
build/sign/install and device validation are outside this project's current
scope.
