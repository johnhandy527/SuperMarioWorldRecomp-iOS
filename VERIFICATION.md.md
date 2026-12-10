# Co-op rollback digest patch set — verification record

Reconstruction of the three artifacts named by `README.md` on
`johnhandy527/SuperMarioWorldRecomp-iOS@main`, written against the current
upstream trees and verified as far as a checkout with no ROM allows.

| Artifact | Repo | State |
|---|---|---|
| `smw_coop_digest.patch` | `mstan/SuperMarioWorldRecomp` | applies cleanly, touched TUs compile |
| `snesrecomp_state_digest_extra.patch` | `mstan/snesrecomp` | applies cleanly, test passes |
| `tests/extra_digest_wire_test.c` | `mstan/snesrecomp` | compiles and passes |
| `harness/run.sh` (+ 2 sources) | game tree | builds and passes all three tests |

## Baselines

Cloned fresh into `/tmp` on 2026-12-10:

```
snesrecomp     ef3bb309  2026-12-09 23:27:54 -0800
               Merge pull request #445 ... perf/phase2-snes-services-20261209
SuperMarioWorldRecomp  b6a47dc  2026-12-09 10:17:18 -0800
               Merge pull request #57 ... fix/shared-display-pacing-20261209
```

Toolchain: `gcc (Debian 12.2.0-14+deb12u1) 12.2.0`.

## Apply

```sh
cd /tmp/snesrecomp
git apply --check -v ../snesrecomp_state_digest_extra.patch
git apply -v ../snesrecomp_state_digest_extra.patch
cp ../tests/extra_digest_wire_test.c tests/netplay/

cd /tmp/SuperMarioWorldRecomp
git apply --check -v ../smw_coop_digest.patch
git apply -v ../smw_coop_digest.patch
```

Output:

```
Checking patch runner/src/netplay/snes_state_digest.c...
Checking patch runner/src/netplay/snes_state_digest.h...
Applied patch runner/src/netplay/snes_state_digest.c cleanly.
Applied patch runner/src/netplay/snes_state_digest.h cleanly.
Checking patch CMakeLists.txt...
Checking patch src/mods/coop/coop_digest.c...
Checking patch src/mods/coop/coop_runtime.c...
Checking patch src/mods/coop/coop_runtime.h...
Checking patch src/smw_cpu_infra.c...
Applied patch CMakeLists.txt cleanly.
Applied patch src/mods/coop/coop_digest.c cleanly.
Applied patch src/mods/coop/coop_runtime.c cleanly.
Applied patch src/mods/coop/coop_runtime.h cleanly.
Applied patch src/smw_cpu_infra.c cleanly.
```

Diffstat:

```
 runner/src/netplay/snes_state_digest.c |  37 +++++++++++++++++++++++++++++---
 runner/src/netplay/snes_state_digest.h |  19 +++++++++++++++-
 2 files changed, 50 insertions(+), 6 deletions(-)

 CMakeLists.txt               |   1 +
 src/mods/coop/coop_digest.c  | 369 ++++++++++++++++++++++++++++++++++++++++++
 src/mods/coop/coop_runtime.c |   9 +
 src/mods/coop/coop_runtime.h |   8 +
 src/smw_cpu_infra.c          |  11 +
 5 files changed, 398 insertions(+)
```

## Build and run

Everything below is one command:

```sh
cd /tmp/SuperMarioWorldRecomp && sh harness/run.sh . /tmp/snesrecomp
```

which expands to:

```sh
# 1. framework wire test (same line tests/run_c_tests.sh uses for the digest test)
gcc -std=c11 -Wall -Wextra -Werror -O1 \
    -I /tmp/snesrecomp/runner/src -I /tmp/snesrecomp/runner/src/snes \
    /tmp/snesrecomp/tests/netplay/extra_digest_wire_test.c \
    /tmp/snesrecomp/runner/src/netplay/snes_state_digest.c \
    /tmp/snesrecomp/runner/src/crc32.c -o /tmp/out/extra_digest_wire_test
/tmp/out/extra_digest_wire_test

# 2. game field-split test
gcc -std=c11 -Wall -Wextra -Werror -O1 \
    -I src/mods/coop -I /tmp/snesrecomp/runner/src -I /tmp/snesrecomp/runner/src/snes \
    harness/coop_digest_test.c src/mods/coop/coop_digest.c \
    src/mods/coop/coop_machine.c src/mods/coop/coop_session.c \
    src/mods/coop/coop_guest.c src/mods/coop/coop_state.c \
    /tmp/snesrecomp/runner/src/crc32.c -o /tmp/out/coop_digest_test
/tmp/out/coop_digest_test

# 3. end-to-end: sidecar -> snes_state_digest_set_extra -> wram -> master
gcc -std=c11 -Wall -Wextra -Werror -O1 \
    -I src/mods/coop -I /tmp/snesrecomp/runner/src -I /tmp/snesrecomp/runner/src/snes \
    harness/coop_wire_integration_test.c src/mods/coop/coop_digest.c \
    src/mods/coop/coop_machine.c src/mods/coop/coop_session.c \
    src/mods/coop/coop_guest.c src/mods/coop/coop_state.c \
    /tmp/snesrecomp/runner/src/netplay/snes_state_digest.c \
    /tmp/snesrecomp/runner/src/crc32.c -o /tmp/out/coop_wire_integration_test
/tmp/out/coop_wire_integration_test
```

Output:

```
=== 1/3 framework: extra digest wire ===
PASSED (0 failures)
=== 2/3 game: folded vs demoted fields ===
PASSED (0 failures)
=== 3/3 wire integration: sidecar -> wram -> master ===
PASSED (0 failures)
=== harness passed ===
```

The existing framework digest test still passes with the patch applied (no
regression in the APU-ring exclusion):

```sh
cd /tmp/snesrecomp
gcc -std=c11 -Wall -Wextra -Werror -O1 -I runner/src -I runner/src/snes \
    tests/netplay/rb_state_digest_test.c \
    runner/src/netplay/snes_state_digest.c runner/src/snes/joypad.c \
    runner/src/snes/apu.c runner/src/snes/spc.c runner/src/snes/dsp.c \
    runner/src/execution_mode.c runner/src/snes/dsp_clock.c \
    runner/src/crc32.c -o /tmp/out/rb_state_digest_test
/tmp/out/rb_state_digest_test
# -> PASSED
```

Touched translation units, compiled individually:

```sh
cd /tmp/SuperMarioWorldRecomp
gcc -std=c11 -O2 -Wall -Wextra -c -o /tmp/out/coop_runtime.o \
    -Isrc -Isrc/mods/coop -Ioverrides/falcon \
    -I/tmp/snesrecomp/runner/src -I/tmp/snesrecomp/runner/src/snes \
    -DSMW_COOP_BUILD=1 -DSMW_DISABLE_LM=1 src/mods/coop/coop_runtime.c
gcc -std=c11 -O2 -Wall -Wextra -c -o /tmp/out/smw_cpu_infra.o \
    -Isrc -Isrc/mods/coop -Ioverrides/falcon \
    -I/tmp/snesrecomp/runner/src -I/tmp/snesrecomp/runner/src/snes \
    -DSMW_COOP_BUILD=1 -DSMW_DISABLE_LM=1 src/smw_cpu_infra.c
# and again without SMW_COOP_BUILD (non-co-op target) -> both clean
```

`src/mods/coop/coop_digest.c` and `runner/src/netplay/snes_state_digest.c` are
compiled as part of the tests above (both at `-Werror`).

## What the tests actually pin

`tests/extra_digest_wire_test.c` (framework, partitions stubbed):

- inert when uninstalled — install, then `snes_state_digest_set_extra(NULL)`,
  and `wram`/`master` return to their exact pre-install values;
- moves `wram` + `master` when installed, while `cpu`, `apu`, `ppu`, `dma`,
  `cart` stay put;
- `snes_state_digest(SNES_DIGEST_PART_WRAM)` == `parts.wram` and
  `snes_state_digest(SNES_DIGEST_PART_MASTER)` == `parts.master`, i.e. the two
  bindings `snes_netplay_rb.c` hands the driver (`host.digest_parts[0]`,
  `host.digest_master`);
- framing domain: "installed, returns 0" (`5b968511`) differs from "not
  installed" (`cbd9ecf0`) even unframed — measured, and the reason the presence
  byte is redundant;
- additive: changing WRAM still moves the digest with the extra installed.

`harness/coop_digest_test.c` (real `coop_machine.c`, `coop_session.c`,
`coop_guest.c`, `coop_state.c`): every folded field moves the digest (session
counters, camera, per-player life/power/reserve/timers/mount/held/inputs/
latches/status flags, entity id/kind/slot/type/owner/target/flags and all 21
mount bytes, actor seat + whole `COOP_GUEST_BYTES` block + fireball identity,
Yoshi sources and their uses, placed eggs, camera focus); every demoted field
does not (`CoopPlayer.x/y`, `half_width`, `height`, actor/entity/mount
`pending`+`visible` OAM pieces, `CoopSession` events and actions).

`harness/coop_wire_integration_test.c`: `SmwCoopDigestInstall()` ->
`snes_state_digest_set_extra()` -> `wram` -> `master`; a co-op life-state
change and an entity spawn/ownership change move the posted master, while
player geometry and entity OAM do not.

## Deliberate deviation from the README's Finding 2

The README says the extra block "only reaches `digest_wram()`" and that the
patch must fold it into the master too. On current upstream that is already
true transitively: `digest_wram()` folds `s_game_digest()` (added 2026-10-16,
`b1f129b9`) and `snes_state_digest_parts()` folds `out->wram` into `master`,
so an installed hook already moved both wire values before this patch.

The framework patch therefore does not "fix" a dead master; it makes the fold
explicit and testable:

- the block is framed (presence byte + LE value) — **correction:** an earlier
  revision of this file claimed this was needed because "not installed" and
  "installed and returning 0" would otherwise be the same domain. Measurement
  refutes that: over a 64-byte prefix, not installed = `cbd9ecf0`, installed
  returning 0 = `5b968511`, framed absent = `b8e959fa`. A CRC is a streaming
  accumulator, so appending four zero bytes does not leave it unchanged. The
  framing guards no real collision;
- the master folds the block as its own term, so a future re-partition of the
  wram digest cannot silently drop the sidecar from the wire (marginal — the
  block already reaches master through `out->wram`);
- `SNES_DIGEST_EXTRA_BYTES` and `snes_state_digest_extra_block()` expose the
  block so the test pins bytes rather than behaviour alone — the one genuine
  benefit.

This is stated here rather than hidden: the README's Finding 2 is inaccurate
about the current upstream, and the patch is a hardening of an already-working
path, not a repair of a broken one. Finding 1 (nothing in SMW installs the
hook) was accurate and is what `smw_coop_digest.patch` fixes.

## Verified vs unverified

Verified:

- both patches `git apply --check` and apply cleanly to `mstan/snesrecomp@ef3bb309`
  and `mstan/SuperMarioWorldRecomp@b6a47dc`;
- `coop_digest.c`, `coop_runtime.c`, `smw_cpu_infra.c` (co-op and non-co-op
  configurations) and `snes_state_digest.c` compile warning-free at `-Werror`;
- the digest block's field split (folded vs demoted) holds against the real
  co-op serializers, including the 21 mount bytes and the full guest block;
- the installed hook moves `wram` and `master` — the exact values the rollback
  host posts — and clears back to the original domain;
- the framework's existing `rb_state_digest_test` still passes.

Stubbed (only what cannot link without the emulator/ROM):

- `cpu_saveload`, `ppu_saveload`, `dma_saveload`, `cart_saveload`,
  `apu_saveload` and `joypad_state_blob` in the two wire tests;
- `g_snes` is a `calloc`'d `Snes` with a 128 KiB `ram` buffer, not a booted
  machine;
- `SmwCoopMachine()` is supplied by the tests instead of linking
  `coop_runtime.c` (which pulls the whole game host);
- `snes_state_digest_set_extra` is stubbed in the field-split test only (the
  integration test uses the real one).

Unverified, and not claimed:

- **No ROM is present, so the game was never built or linked.** The full
  CMake build (`SuperMarioWorldCoopSNESRecomp`) did not run; only the touched
  translation units were compiled.
- **No two-peer soak, no rollback session, no real `FRAME_COMMIT`/`POST`
  exchange.** The patch makes co-op forks *visible*; it does not prove there
  are none.
- **No iOS build, archive, install or device run.**
- The 16 KiB cap is exercised only through the synthetic overflow path
  (`placed_count = 100000`); no real session reached it.
- Nothing was committed or pushed. The patches are ready to commit.

## Change it later

`COOP_DIGEST_VERSION` is `1u` in `src/mods/coop/coop_digest.c` and is folded as
the second word of the block. The encoding is positional; adding, removing,
reordering or resizing a folded field reinterprets every later word, so any
field-set change must bump the version. `SmwCoopDigestVersion()` returns it for
logs and for a tripwire in tests.
