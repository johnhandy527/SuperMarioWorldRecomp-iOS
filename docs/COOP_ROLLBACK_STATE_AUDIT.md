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

## Digest coverage

The framework's SNES digest already covers the CPU, WRAM/SNES tail registers,
APU simulation state, PPU, DMA and cartridge partitions. Its
`snes_state_digest_set_extra` hook is folded into the WRAM partition. Before this
change, the SMW game did not register that hook, so the native co-op sidecar could
be restored by rollback without contributing to the peer state digest.

This branch closes that gap:

- `coop_machine_digest` computes the digest from the exact bytes emitted by
  `coop_machine_save`, including its schema/layout identity and CRC. Snapshot
  coverage and co-op digest coverage therefore share one serializer.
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

## Remaining verification boundary

The source changes and tests are committed on an isolated audit branch. They
still need the repository's CI/build environment to compile and execute the
updated test target. This work does not claim that the test binary has run,
that the framework rollback suite has been rerun against this fork, or that a
two-peer rollback replay has been validated. Physical-device build/sign/install
and device validation are outside this project's current scope.
