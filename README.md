# Co-op state in the rollback digest

Two patches plus one test, covering the gap found in the SMW Recomp rollback
audit: `CoopMachine` is snapshotted but never digested, so two peers can fork
inside native co-op and still post a matching `FRAME_COMMIT` / `POST`.

| File | Repo | What it does |
|---|---|---|
| `smw_coop_digest.patch` | SMW game tree | Adds `SmwCoopDigest()` / `SmwCoopDigestInvalidate()`, installs it via `snes_state_digest_set_extra()` from the save path |
| `snesrecomp_state_digest_extra.patch` | `snesrecomp` | Folds the extra block into `wram` and the master, where the rollback host actually reads it |
| `tests/extra_digest_wire_test.c` | `snesrecomp` | Pins both directions: inert when nothing is installed, moves `wram` + `master` when something is |
| `harness/` | — | Local proof that the digest block compiles and behaves: `sh harness/run.sh` |
| `ios-proof/` | — | Why the fork's IPA workflow archives a non-playable shell: `sh ios-proof/proof_run.sh` |

## Why two patches

Finding 1 (game side): `snes_state_digest_set_extra()` has one reference in the
whole framework — its own definition. Nothing installs a game-owned digest, and
SMW's `src/` never mentions `digest`. So the co-op sidecar cannot conflict.

Finding 2 (framework side): even after installing it, the block only reaches
`digest_wram()`. The rollback host binds `host.digest_master` to
`SNES_DIGEST_PART_MASTER` and `host.digest_parts` to `{wram, apu, ppu}`, and
`rb_state_digest_test.c` exercises only `snes_state_digest_apu_of()`. A game
that installs an extra digest would change a value nothing on the wire reads.

## Apply order

```sh
# 1. framework
cd snesrecomp
git apply ../snesrecomp_state_digest_extra.patch
cp ../tests/extra_digest_wire_test.c tests/netplay/
# add a target next to rb_state_digest_test in tests/netplay/CMakeLists.txt
# (or build it the same way that harness is built), then run it

# 2. game
cd ../
git apply smw_coop_digest.patch
```

Both patches are context-relative and were written against
`mstan/SuperMarioWorldRecomp@main` and `mstan/snesrecomp@main` as of
2026-12-10. `src/**` on `johnhandy527/SuperMarioWorldRecomp-iOS@main` is
byte-identical to upstream, so they apply there unchanged.

## What the digest folds

Simulation the co-op layer keeps outside WRAM:

- session counters, camera block, per-player life/power/reserve/timers/
  mount/held object/inputs/latches/status flags
- entity identity, ownership, target, flags, and all 21 mount bytes
- Yoshi sources and their remaining uses
- per-actor seat, the whole `COOP_GUEST_BYTES` guest block, fireball identity
- placed eggs, camera focus

Demoted to presentation, deliberately not folded (folding them would report
forks that are not forks):

- `CoopPlayer.x/y`, `half_width`, `height` — the mount/presentation pass
  rewrites these; the authoritative values are bound into the guest block and
  WRAM, which the framework already digests
- `CoopMount.x/y` and every `pending`/`visible` OAM piece
- `CoopSession` events and actions — ordered streams that only change as a
  consequence of an agreeing simulation

## Change it later

`COOP_DIGEST_VERSION` is the domain version. Any change to the folded field
set must bump it: the value is a CRC over a positional encoding, so adding or
removing a word silently reinterprets every later field. Peers must run the
same build anyway (the session refuses mismatched builds), so the bump is
documentation and a tripwire, not a negotiation.

## Still open after this

- **No live soak.** Upstream's `ROLLBACK.md` still says "landed, unsoaked".
  This patch makes co-op forks *visible*; it does not prove there are none.
- **Scope of local verification.** The digest block (the code in
  `smw_coop_digest.patch` hunk 3, verbatim) compiles and the harness in
  `harness/` passes against the real `coop_session.h` / `coop_machine.h`:
  `sh harness/run.sh`. The patch is not applied to a full checkout, and
  `src/smw_cpu_infra.c` was not compiled. Full-repo build and a two-peer soak
  remain unverified.
- **`extra_digest_wire_test.c` stubs the partitions.** It proves the extra
  reaches `wram` and `master`; it does not exercise a real game state.
- **Buffered cap.** The encoding is ~4 KiB at most (entities are capped at 22
  by `coop_machine_load`, which is what bounds the otherwise unbounded
  `source_count`/`placed_count`); the 16 KiB cap and the length checks make
  overflow visible rather than silent.