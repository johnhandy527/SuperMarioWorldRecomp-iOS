# Co-op state in the rollback digest

One load-bearing patch, one hardening patch and one wire test, covering the gap
found in the SMW Recomp rollback audit: `CoopMachine` is snapshotted but never
digested, so two peers can fork inside native co-op and still post a matching
`FRAME_COMMIT` / `POST`.

| File | Repo | What it does |
|---|---|---|
| `smw_coop_digest.patch` | SMW game tree | **Load-bearing.** Adds `SmwCoopDigest()` / `SmwCoopDigestInvalidate()`, installs it via `snes_state_digest_set_extra()` from the save path |
| `snesrecomp_state_digest_extra.patch` | `snesrecomp` | **Optional hardening, guards no real collision.** Frames the block and folds it into `master` as its own term; the wire already carried the value without it, and unframed zeros already hash differently from an absent hook (measured below) |
| `tests/extra_digest_wire_test.c` | `snesrecomp` | Pins both directions: inert when nothing is installed, moves `wram` + `master` when something is |
| `harness/` | — | Local proof that the digest block compiles and behaves: `sh harness/run.sh` |

> An earlier revision of this table also listed an `ios-proof/` row
> (`sh ios-proof/proof_run.sh`). That directory does not exist, and neither does
> any other source this file could rely on: `proof_run.sh` sits alone at the
> repository root, and the three C files plus the `include/` directory it
> compiles — `smw_ios_game_harness.c`, `hoststub.c`, `proof.c` — are present on
> none of the 24 branches. As committed, the script cannot run. The IPA-workflow
> finding it was meant to demonstrate is not substantiated by anything in the
> tree, so it is not claimed here.

## Why two patches

Only the first is load-bearing. The second is hardening, and saying otherwise
would misdescribe the current framework.

Finding 1 (game side): `snes_state_digest_set_extra()` has one reference in the
whole framework — its own definition. Nothing installs a game-owned digest, and
SMW's `src/` never mentions `digest`. So the co-op sidecar cannot conflict, and
until something installs it **the hook is a no-op**: the sidecar is snapshotted
but absent from the digest. This is the real defect, and
`smw_coop_digest.patch` is what fixes it.

Finding 2 (framework side) — **the original claim was wrong.** An earlier
revision of this file said the block "only reaches `digest_wram()`" and that a
patch was needed to get it onto the wire. That is not what current
`snesrecomp` does. At `ef3bb30`, `digest_wram()` already folds the hook's value:

```c
if(s_game_digest) {
    uint32_t game=s_game_digest();uint8_t bytes[4];
    for(unsigned i=0;i<4;++i)bytes[i]=(uint8_t)(game>>(i*8));
    crc=crc32_update(crc,bytes,sizeof(bytes));
}
```

and `snes_state_digest_parts()` folds `out->wram` into `master` (line 201),
which is exactly the value `snes_netplay_rb.c` binds to `host.digest_master`
while `host.digest_parts[0]` takes `wram`. So an installed hook already moved
both wire values; the runtime path was never dead. `rb_state_digest_test.c`
exercising only `snes_state_digest_apu_of()` was a *test coverage* gap, not an
absent wire.

What the framework patch adds, then, is not a repaired path. It is worth being
precise about this, because an earlier revision of this file made a specific
factual claim that turns out to be false.

**The false claim.** That revision said the bare fold is additive and unframed,
so "installed and returning 0" and "not installed" produce the same digest, and
that a presence byte was therefore needed. **That is wrong.** A CRC is a
streaming accumulator, not a sum: appending four zero bytes does not leave it
unchanged. Measured against the framework's real `crc32.c` over a 64-byte
prefix:

| Case | Digest |
|---|---|
| not installed | `cbd9ecf0` |
| installed, returns 0 (prefix ‖ `00 00 00 00`) | `5b968511` |
| framed, absent (prefix ‖ `00 00 00 00 00`) | `b8e959fa` |

The two states were already distinct before any patch. **The presence-byte
framing guards no real collision** — it distinguishes a case that could not
collide in the first place. Do not apply the framework patch for that reason.

What the framework patch does still buy, and what it does not:

- **Framing — no real benefit.** As measured above, unframed zeros already hash
differently from an absent hook. The presence byte is redundant.
- **An explicit `master` term — marginal.** The block reaches `master`
transitively through `out->wram`. Folding it directly only protects against a
future re-partition of the `wram` digest.
- **Visibility for tests — real but small.** `SNES_DIGEST_EXTRA_BYTES` and
`snes_state_digest_extra_block()` expose the block so tests can pin bytes
rather than behaviour.

So the framework patch is optional hardening with one genuine (testability)
benefit and one claimed benefit that measurement refutes. The game-side patch
stands on its own: without it the sidecar is not digested at all, which is the
actual fork bug.

## Apply order

```sh
# 1. game — the load-bearing patch
cd SuperMarioWorldRecomp
git apply ../smw_coop_digest.patch

# 2. framework — hardening: framing + explicit master term
cd ../snesrecomp
git apply ../snesrecomp_state_digest_extra.patch
cp ../tests/extra_digest_wire_test.c tests/netplay/
# add a target next to rb_state_digest_test in tests/netplay/CMakeLists.txt
# (or build it the same way that harness is built), then run it
```

The order does not matter — neither patch touches the other's files — but the
game side is the one that must not be skipped. The framework patch without the
game patch changes nothing on the wire, because nothing installs the hook.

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
- **Scope of local verification.** Both patches `git apply --check` clean and
  apply to `mstan/snesrecomp@ef3bb309` and
  `mstan/SuperMarioWorldRecomp@b6a47dc` (`main`, 2026-12-10). The harness in
  `harness/` passes — framework wire test, field split against the real
  `coop_machine.c` / `coop_session.c` / `coop_guest.c` / `coop_state.c`, and
  sidecar → `wram` → `master` — and `coop_runtime.c` and `src/smw_cpu_infra.c`
  compile warning-free at `-Werror` in both `SMW_COOP_BUILD=1` and non-co-op
  configurations, with the framework's existing `rb_state_digest_test` still
  passing. See `VERIFICATION.md` for the command/output record. **No ROM is
  available, so the full game was never built or linked, only the touched
  translation units**: a full CMake build (`SuperMarioWorldCoopSNESRecomp`) and
  a two-peer soak remain unverified.
- **`extra_digest_wire_test.c` stubs the partitions.** It proves the extra
  reaches `wram` and `master`; it does not exercise a real game state.
- **Buffered cap.** The encoding is ~4 KiB at most (entities are capped at 22
  by `coop_machine_load`, which is what bounds the otherwise unbounded
  `source_count`/`placed_count`); the 16 KiB cap and the length checks make
  overflow visible rather than silent.