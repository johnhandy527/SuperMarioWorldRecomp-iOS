# Merge plan — 19 open PRs, `johnhandy527/SuperMarioWorldRecomp-iOS`

Written 2026-12-10 from evidence already gathered in this thread: the PR review
(static `git diff` / `git merge-tree` against real remote refs), the digest
reconciliation (with measurements), the CI diagnosis (with local reproduction),
and the iOS document audit.

**Status of this document:** the plan is complete except for one open item —
the Phase 0 submodule-pin decision, which is **PENDING** because the empirical
ancestry measurement across the `snesrecomp` pins was requested but not
completed. Section 3 states exactly what is known, what is missing, and the
criteria that decide it, so it can be closed with a small number of commands.

**Scope and honesty:** everything below is static analysis. No ROM, no Apple
hardware. Nothing here has been built, run on a device, or merged. Where a
claim rests on a measurement, the measurement is cited; where it rests only on
reading code, it says so.

---

## 1. The most important correction: this is not one stacked chain

The PRs were described as a linear stack #2 → #19. They are not. Ancestry
checks against the real refs give **three disjoint stacks plus one orphan**:

```
iOS host stack
  #2  ios/native-host-integration        → main
   ├─ #3  ios/native-lifecycle-renderer  → #2
   │   └─ #4  ios/direct-ip-join         → #3
   │       ├─ #5  ios/rollback-jsonl-telemetry → #4
   │       └─ #9  netplay/impairment-proxy-pcm-capture → ios/direct-ip-join
   └─ #14 fix/ios-cmake-network-sdk-compat → #3
       └─ #15 audit/deterministic-ios-frame-clock → #14
           ├─ #17 feature/time-trial-mode → #15
           │   └─ #18 feature/apple-ed25519-official-record-verification → #17
           └─ #19 part10/ipa-packaging-desktop-link-fixes → #15

rollback-correctness stack
  #10 audit/rollback-state-coverage → #2
   └─ #11 test/deterministic-replay-coop-scenarios → #10
       └─ #12 integration/generated-frame-rollback-replay → #11
           └─ #13 test/rom-backed-generated-replay → #12
               └─ #16 test/rom-backed-rollback-verification → #13

docs stack — ORPHAN BASE
  #6 netplay/latency-adaptive-prediction → docs/remove-physical-device-validation
  #7 netplay/snapshot-replay-cost-profiling → same
  #8 netplay/network-stress-validation → same
     (`docs/remove-physical-device-validation` has NO PR of its own)
```

Six of the nineteen stated base→head pairs were wrong. #6/#7/#8 do not sit on
the netplay chain at all — they sit on a branch nobody has reviewed, and that
branch rewrites gate 4 and renames `validate_two_device_run.py` to
`validate_peer_traces.py`.

**Consequence:** there is no single rebase order. Each stack is independent
except where noted in §6, and the two places they touch (#10's digest and #12's
admission fix versus #15) are called out explicitly.

---

## 2. What must be fixed before any PR is reviewed again

These are three cheap, independent repairs. None touches the pin question, and
all three can land today.

### 2.1 `native-coop.yml` — `main` is permanently red on a YAML typo

`.github/workflows/native-coop.yml` lines 43–45:

```yaml
      - name: Test incomplete installs and saved co-op selection
        run: python tools/test_mod_catalog.py
              Release IPA
```

`run:` is a plain YAML scalar, so the indented continuation folds into it and
the step executes `python tools/test_mod_catalog.py Release IPA`. The script's
argparse accepts only `--engine/--ui/--mod-core/--out`, so it exits **2**
(reproduced). Run correctly, it passes. Introduced by `df5ff3b`, which
"repaired" invalid YAML from `d96f3cd` one minute earlier. Last green `main`
co-op run: `f611086e`. Every run since is red, including the three
README-only pushes, which merely re-ran the broken file.

**Fix:** delete that one line. A corrected file is at
`files/workflows/native-coop.yml` (verified: `git diff` against a fresh clone
is exactly `1 file changed, 1 deletion(-)`). `feature/time-trial-mode` already
has this line removed.

**Why it matters more than tidiness:** `main` has been continuously red since
9 Dec, which masks any real co-op regression.

### 2.2 Web-UI paste artefacts in `.github/`

| Path | Size | Action |
|---|---|---|
| `.github/workflows/"Native iOS target"` | 8 B, content `Release` | delete — GitHub tries to parse it and fails |
| `.github/workflows/.github/workflows/ios-probe.yml` | 1 B | delete — buried, never read |
| `.github/workflows/.github/workflows/build-ios.yml` | 11 KB | **move** to `.github/workflows/build-ios.yml` or delete |
| `.github/workflows/docs/IOS_PORT_AUDIT.md` | 12.7 KB | `git mv` to `docs/` |

**Finding worth stopping on:** `main` has **no** `ios-app-build.yml` and no
`ios-native-target.yml` — both exist only on `feature/time-trial-mode`. The real
iOS workflow on `main` is buried one directory too deep to ever run. **So `main`
has no iOS CI at all**, which is why the "Xcode iOS app archive and unsigned
IPA" successes people point at belong to a branch, not to `main`.

### 2.3 The two failing branch workflows

**`Native iOS game target (macOS)`** dies at step 5, before configure/compile —
so steps 6–12, including the iOS static target compile, have never run once.
Cause: `test/ios/test_deterministic_frame_contract.py` asserts the old
one-argument `smw_ios_complete_raster_frame(uint32_t frame)`, but `35335d6`
changed it to `smw_ios_complete_raster_frame(uint32_t frame, uint16_t player1,
uint16_t player2)`. The feature code is correct; the test is stale.

**Critical detail:** unittest aborts a method at its first failed assertion, so
CI shows only lines 15 and 33. **Lines 27 and 37 fail immediately after you fix
15.** All four literals must change.

**`Desktop executable regression`** — two real link errors:

1. Duplicate `SmwFalconOnStateLoaded`: defined empty at
   `src/smw_setup_host_stubs.c:122` and for real at
   `overrides/falcon/falcon_smw_adapter.c:1283`. `CMakeLists.txt:5` globs all
   `overrides/*/*.c`, and the stub is appended whenever
   `SNESRECOMP_SETUP_HOST=ON` — which CI always sets. 24 failures in 24 runs;
   invisible to ROM-backed local builds.
2. Undefined `snes_netplay_soft_exit_to_lobby`: the branch bumps the
   `snesrecomp` pin to `20ffc10`, whose per-target adapter list drops
   `snes_host_session.c`, which defines it and is called from
   `snes_host_app.c:170`.

**Sequencing warning:** the same stub/adapter pair is in `SMW_IOS_TITLE_SOURCES`
(`CMakeLists.txt:100`). Fixing 2.3's first half only gets the iOS job as far as
its own duplicate-symbol link failure. **Fix both together.**

---

## 3. Phase 0 — PENDING: the `snesrecomp` pin decision

### What is established

- `main` pins upstream `snesrecomp@af3c345` (upstream PR #443, 2026-12-09).
- #2 pins `johnhandy527/snesrecomp@05580d0`, and **`af3c345` is not an ancestor
  of `05580d0`** — the fork line branched at `0c9d830` on 7 Dec. `git merge-tree`
  reports `CONFLICT (submodule): Merge conflict in snesrecomp`.
- There is a **5-way pin fan**, not a line: `05580d0` (#2), `e4067b9` (#3),
  `a424d84` (#5), `20ffc10`, `34663d4` (#19). `#5`'s `a424d84` is a dead-end
  tip nothing descends from.
- `#10`'s gitlink is `0c9d830c`, which is **21 commits behind** `05580d02` (its
  own base). Merging #10 as-is rolls the framework pin backwards.
- The digest path is **not** part of the divergence: `snes_state_digest.c` at
  `05580d02` is byte-identical to upstream `ef3bb309`.
- Fork-only symbols named by the review, to be verified: `snesrecomp_add_ios_game`,
  `snesrecomp_ios_host_iterate`, `snesrecomp_host_engine_boot`, `ios_host.*`,
  `host_engine.*`, a digest `extra` hook, `snes_netplay_rb_set_replay_frame`, and
  a `snes_netplay_soft_exit_to_lobby` fix.

### What is missing

The ancestry matrix across all eight pins, the exact fork-only inventory with
file/line evidence, the reverse diff (what upstream has that the fork lacks),
and an upstreamability judgement per item. These are cheap to obtain:

```sh
git clone https://github.com/johnhandy527/snesrecomp jh && \
git clone https://github.com/mstan/snesrecomp up
cd jh && git remote add up ../up && git fetch up
for a in <pins...>; do for b in <pins...>; do
  [ "$a" != "$b" ] && { git merge-base --is-ancestor $a $b && echo "$a < $b"; }
done; done
git log --oneline 0c9d830..05580d0          # fork-only commits
git diff --stat af3c345...05580d0           # fork vs upstream
git grep -l snesrecomp_add_ios_game af3c345 -- . || echo "absent upstream"
```

### The two options, and what already leans each way

**Option A — upstream the fork's iOS work onto `af3c345`+, drop the `.gitmodules`
repoint.** Leans on: the divergence is confined to iOS host additions rather
than core framework changes; the digest path is already identical; upstream is
actively maintained and the fork will otherwise accumulate merge debt on every
release. Costs: an upstream PR on `mstan/snesrecomp`, and #2 cannot merge until
it lands (or until it carries the patches temporarily).

**Option B — accept a documented fork pin, keep `.gitmodules` on the fork, and
resolve #2's submodule conflict explicitly in its own commit.** Leans on: if the
iOS host surface is large or editorially contentious upstream, Option A could
stall indefinitely and block the entire stack. Costs: every future upstream
release must be merged across a diverged framework, and #5's `a424d84` and #10's
`0c9d830c` must still be forward-ported or dropped.

**Decision criteria, in order of weight:**
1. If the fork-only surface is small and generic → **A**.
2. If it is large and platform-specific but reviewable in one PR → **A**, with a
   temporary in-tree patch series until it lands.
3. If it is large and upstream is unresponsive or the change would be rejected
   on scope grounds → **B**, with the pin documented in `ios/README.md` and a
   standing rebase task per upstream release.
4. Either way, **#2 must not merge with a `.gitmodules` URL change that
   silently redefines the framework** without a written decision recorded in the
   PR. "Take theirs" currently deletes `snesrecomp_add_ios_game` and friends;
   "take ours" silently replaces upstream state. Both are unacceptable as a
   side effect of a conflict resolution.

### Acceptance test for Phase 0

Phase 0 is done when: one pin is chosen; `.gitmodules` and every branch's
gitlink either match it or are deliberately rebased onto it; #2's conflict is
resolved in a commit whose message states which framework state won and why; and
`#10`'s gitlink is no longer behind its base.

### Consequence of leaving it pending

Phases 1–5 below are still correct, but **every rebase in them targets "the
chosen pin"**, and Phase 1 cannot start. The hygiene work in §2 and Phase 5's
game-side hardening are pin-independent and can proceed regardless.

---

## 4. Phase 1 — `#2`, rebased, with the frame bug fixed

**Entry:** Phase 0 decided.

`#2` adds 23 files: the UIKit app (`SMWGameViewController.m`, 606 L), audio
output, lobby bridge, iOS descriptor, CMake iOS target — and repoints
`.gitmodules`.

**The blocking defect:** `src/ios/smw_ios_game.c:293-294` calls
`snesrecomp_host_engine_run_frame`, which is

```c
return RtlRunFrame(input_word) ? 1 : 0;      // runner/src/host_engine.c:12
```

and `RtlRunFrame` ends in `return false;` (`common_rtl.c:1106`). The iOS host
stops on `result < SNES_IOS_FRAME_STALLED`, so **the app cannot run a single
frame** — while the PR body claims a working 256×224 PPU surface and co-op
composition.

**Operations:**
1. Rebase `ios/native-host-integration` onto the chosen pin.
2. Resolve the submodule conflict per Phase 0, in its own commit.
3. Land #12's fail-closed admission fix (`SmwRunHostFrame`, `abort()` on
   non-admission) **into #2**, not into #15. Without it #2 ships an app that
   dies on tick 1.
4. Fix the specific stale test in §2.3 if the iOS target workflow now runs.

**Acceptance:** the iOS static target compiles; the host reports
`FRAME_ADVANCED` for a tick; no PR body claims a capability the code lacks.

---

## 5. Phase 2 — `#3`, rewritten, not merged

**Entry:** #2 merged.

`#3` is **not** a fast-forward on #2: `git merge-tree` reports **add/add
conflicts** on `CMakeLists.txt` and all five `ios/App/*` sources. Its tree also
**deletes** `ios/App/SMWAudioOutput.m` and `src/ios/smw_ios_lobby_bridge.c` that
#2 added — directly contradicting its own body ("keep the existing … application
delegate … audio"). It also pins the framework **backwards**.

**Disposition: do not merge. Rewrite as an incremental patch** containing only:
Metal renderer, `src/smw_game_runtime.c`, CI workflows, lifecycle extraction.
Keep #2's audio output and lobby bridge. Do not take #3's pin.

**Acceptance:** rebased diff touches only new files plus additive CMake lines;
`SMWAudioOutput.m` and `smw_ios_lobby_bridge.c` still present.

---

## 6. Phase 3 — `#4`, then `{#5, #9}`

**Entry:** Phase 2 merged.

**`#4`** joins the Direct-IP TCP handshake and RNet LAN UDP. **Defect:**
`src/ios/smw_ios_game.c:249` sets `config.rollback = 1` **unconditionally**, and
the pinned framework no longer makes rollback opt-in
(`runner/recomp_net.cmake:187` calls `snesrecomp_enable_rollback(${target})`
from `snesrecomp_enable_recomp_net`). So #4 turns every Direct-IP match into a
rollback match — against gate 5, which says rollback must not be silently
enabled.

**Gate this on gates 3 and 4** (§8). Until the digest no longer includes
presenter state and gate 4 has real coverage, **#4 should not merge**, because
it is the PR that switches rollback on in practice.

**`#5`** (JSONL telemetry) pins `a424d84`, a dead-end fork tip nothing descends
from, and `git merge-tree #5 + #14` reports a submodule conflict. Merging #5 and
#14 in either order drops one side's commits and then fails to link
(`smw_ios_game_configure_telemetry`, `smw_ios_game.c:312`).

**Operations:** rebase #5 onto the chosen pin and forward-port the telemetry
commits. **`#9`** (impairment proxy + PCM capture) is clean on its base and
independent — it can merge any time after #4. It captures at the device pull
boundary (`SMWGameViewController.m:116`), i.e. presentation, not simulation,
which is consistent with `ROLLBACK.md` §5.1.

**Acceptance:** with no environment variable set, a Direct-IP match logs
delay-sync; rollback only when explicitly requested.

---

## 7. Phase 4 — `#14` → `#15` → `{#17 → #18, #19}`

**Entry:** Phase 3 merged.

**`#14`** is the most misleading PR in the stack. Its body says "keep the
existing desktop executable path". Its CMake change **removes** `src/smw_rtl.c`,
`src/smw_00.c`, Falcon combat/presentation and the plugin from the desktop
target when `SNESRECOMP_SETUP_HOST=ON`, substituting `RunOneFrameOfGame(){}` and
`SmwDrawPpuFrame(){}` (`src/smw_setup_host_stubs.c:14-20`). The desktop
regression job builds with exactly that flag and only asserts some files
compiled — it never checks the frame function is real. **This is also the source
of §2.3's duplicate symbol.**

**Operations:** rewrite so the stub swap is opt-in and separate from the iOS
CMake fix; add an assertion that `src/smw_rtl.c` is still compiled in the
desktop configuration. Fix the duplicate `SmwFalconOnStateLoaded` here.

**`#15`** — "fix deterministic iOS simulation ticks" — still calls the
always-false wrapper in **all three** paths: `smw_ios_game.c:73` (rollback
callback, discarded with `(void)`), `:175` (netplay → `FRAME_ERROR`), `:188`
(offline → `FRAME_STALLED`). So offline never increments `simulation_tick` and
netplay stops on tick 1: **the PR's entire subject is unreachable.** Its new
`test/ios/ios_host_frame_clock_test.c` mocks the framework host, so it cannot
see this.

**`#15` conflicts textually with `#12`** in `src/ios/smw_ios_game.c` and
`smw_ios_game.h`. **#12's admission fix must be inside #15 before #15 merges**
— either by landing Phase 1 first (preferred; #2 already carries it) or by
rebasing #12 onto #15's final state.

**`#17`** (Time Trial, replays, ghosts) is sound: no wall-clock reads in
`time_trial.c`, and it correctly disables itself when `snes_netplay_active()`.
**`#18`** (CryptoKit Ed25519) is sound and fails closed both ways. **`#19`**'s
"desktop link fix" is not in this repo at all — it is a commit inside the
personal framework fork, so it depends on Phase 0's outcome.

**Acceptance:** offline advances `simulation_tick`; netplay reaches frame 600
without a stall; desktop regression asserts the real frame path compiles.

---

## 8. Phase 5 — `#10` → `#11` → `#12` → `#13` → `#16`

**Entry:** Phase 1 merged (this stack bases on #2, not on the iOS app chain) and
Phase 0 decided.

### `#10` — keep it, harden it, rebase it

`#10` **does** implement a co-op digest: `coop_machine_digest()` at
`src/mods/coop/coop_machine.c:411`, installed once from `SmwCoopInstallHooks()`
at `coop_runtime.c:232` via `snes_state_digest_set_extra()`. This supersedes the
standalone patch set in `files/` — see `files/reconcile/RECONCILIATION.md`.
Discard the patch set; port three things from it:

1. **Fail closed** to `COOP_DIGEST_UNAVAILABLE = 0xFFFFFFFF` instead of
   returning 0 on serialization failure. `0` also means "co-op inactive", so two
   failed peers currently agree on a constant and never fork.
2. **Rate-limit** the failure log (currently once per process).
3. **Assert** in `test/coop/session_test.c` that a live digest is neither `0`
   nor the sentinel.

Ready to apply: `files/reconcile/coop_digest_hardening.patch` (applies clean to
`edc39aa3`, compile-checked).

**`#10` also violates gate 3 and must be fixed before it merges.** Its digested
bytes include presentation state — `pending`/`visible` pixel arrays serialized
at `coop_machine.c:336-390`. Those are written by `SmwCoopPresentationLatch`,
whose first line is `bool level=SmwRendererIsLevelScene()`; `level_scene` is a
**static host bool** (`smw_renderer.c:53`) that is *not* in
`SmwRendererSaveExtra` and is **forced false on load**
(`smw_renderer.c:171` via `SmwRendererResetScene()`). On any fade or retained
mode the original tick latches with `level_scene=true` and the replay with
`false` → different `visible` bytes → **a WRAM-partition fork on a correct
machine.** `docs/COOP_ROLLBACK_STATE_AUDIT.md:95-97` claims this is excluded;
the code says otherwise.

**Operations, in order:** rebase onto the chosen pin (its gitlink is 21 commits
behind); apply the hardening patch; demote the presentation fields from the
digest (the field split in `files/README.md` §"What the digest folds" is the
list); keep the transactional-restore work, which is sound.

### `#11`, `#13`, `#16` — replace, do not merge as-is

- **`#11`** does not test the game. `test/coop/deterministic_replay_test.c:82-84`
  does `p->x+=2; p->y-=1;` and a private `commit_actions()`; it never runs guest
  code, WRAM, APU or the framework rollback path, and sets `input_seat=4/9`
  (`:36`), which `SmwCoopHostFrame` treats as disconnected. It proves a
  hand-rolled model is deterministic against its own snapshot.
- **`#13`** genuinely reuses the production callback, but its checkpoint is
  **frame 32 from power-on with zero input** — boot/attract. Reference and
  "corrected" arms are both run through the replay path, so live≠replay is never
  tested.
- **`#16`** extends that to ticks 32–47 with three injected inputs. The pass
  condition `predicted != reference` is satisfiable by the joypad mirror alone:
  SMW's NMI polls `HW_JOY` into `$15-$18`, which are inside the digested WRAM.
  **The test can go green having corrected nothing.**

**Phase 5's real acceptance test** is the one nobody has written: a two-peer
replay at a real gameplay frame with injected late input across pickup
arbitration, death/recovery, mount ownership, room transition and a save
boundary, comparing per-tick digests. Until that exists, **gate 4 stays open**
and #4 must not merge.

### `#12` — the best PR in the chain

It wires the rollback callback to `SmwRunHostFrame`, adds `SmwSetRollbackReplay`,
and documents a real framework defect (`RtlRunFrame` returns `false` both for a
rejected frame and after normal completion). Fail-closed. Ship it — after
rebasing onto #15's final `smw_ios_game.c`, which is the one unavoidable textual
reconciliation in the plan.

---

## 9. Disposition of all 19 PRs

| PR | Branch | Verdict | Disposition |
|---|---|---|---|
| #2 | ios/native-host-integration | needs work | **rebase + fix frame bug, then merge** (Phase 1) |
| #3 | ios/native-lifecycle-renderer | misleading | **rewrite as incremental**, do not merge as-is (Phase 2) |
| #4 | ios/direct-ip-join | needs work | merge **after** gates 3–4 close; un-force rollback (Phase 3) |
| #5 | ios/rollback-jsonl-telemetry | needs work | rebase + forward-port telemetry (Phase 3) |
| #6 | netplay/latency-adaptive-prediction | needs work | **hold** — orphan base; docs only; references a script that exists nowhere |
| #7 | netplay/snapshot-replay-cost-profiling | needs work | **hold** — orphan base; claims review at the wrong pin |
| #8 | netplay/network-stress-validation | needs work | **hold** — orphan base; correctly declares relay BLOCKED |
| #9 | netplay/impairment-proxy-pcm-capture | sound | merge after #4; independent of #5 |
| #10 | audit/rollback-state-coverage | needs work | rebase, harden, **demote presentation fields** (Phase 5) |
| #11 | test/deterministic-replay-coop-scenarios | misleading | **replace** with a real replay test |
| #12 | integration/generated-frame-rollback-replay | sound | merge; rebase onto #15's final state |
| #13 | test/rom-backed-generated-replay | needs work | extend to gameplay frames, test live≠replay |
| #14 | fix/ios-cmake-network-sdk-compat | misleading | **rewrite**; the stubs silently replace the desktop frame path (Phase 4) |
| #15 | audit/deterministic-ios-frame-clock | misleading | **add #12's admission fix first**, then merge (Phase 4) |
| #16 | test/rom-backed-rollback-verification | needs work | extend to real gameplay; currently can pass vacuously |
| #17 | feature/time-trial-mode | sound | merge (Phase 4) |
| #18 | feature/apple-ed25519-official-record-verification | sound | merge after #17 |
| #19 | part10/ipa-packaging-desktop-link-fixes | misleading | merge after #15; its link fix is in the framework fork |
| — | `docs/remove-physical-device-validation` | — | **give it a PR or fold it into #6–#8**; it rewrites gate 4 and has no review |

---

## 10. Gate status by phase

| Gate | Now | After Phase 1 | After Phase 4 | After Phase 5 |
|---|---|---|---|---|
| 1. Snapshot includes `CoopMachine` sidecar | ✅ already on `main` (`common_rtl.c:1205`, `smw_cpu_infra.c:135-158`) | ✅ | ✅ | ✅ |
| 2. Transactional restore via preflight | ✅ already on `main` (`common_rtl.c:1242`) | ✅ | ✅ | ✅ |
| 3. Digest excludes host/presenter state | ❌ (`coop_presentation.c:82`, `coop_machine.c:336-390`) | ❌ | ❌ | ✅ after demotion |
| 4. Two-peer replay with injected late input | ❌ (no real coverage anywhere) | ❌ | ❌ | ✅ **only if** a real gameplay test is written |
| 5. delay-sync unchanged, rollback not silently on | ❌ (`#4`, `smw_ios_game.c:249`) | ❌ | ✅ after #4 rebase | ✅ |

Also from `ROLLBACK.md` §5, two SNES-specific constraints worth tracking: the DSP
output ring must be excluded from the digest and preserved on load, and
`RtlRollbackSaveToMemory` does **not** blank the output ring while
`RtlNetplaySnapshotToMemory` does (`common_rtl.c:1631` vs `:1676-1684`). Benign
today because load preserves the live ring, but any snapshot byte-hash or
cross-peer snapshot comparison will fork spuriously.

---

## 11. What I would do this week

1. Delete the stray `Release IPA` line; commit with `files/workflows/native-coop.yml`.
2. Delete the quoted-filename file and the 1-byte nested workflow; `git mv`
   `IOS_PORT_AUDIT.md` to `docs/`; decide on the buried `build-ios.yml`.
3. Fix all four literals in `test/ios/test_deterministic_frame_contract.py`.
4. Fix the duplicate `SmwFalconOnStateLoaded` **and** the missing
   `snes_host_session.c` in one change.
5. Merge the corrected `native-coop.yml` onto `main` so `main` stops being red.
6. Run the Phase 0 ancestry measurement (eight pins, two clones, §3) and decide
   A or B. Record the decision in #2's submodule-resolution commit.
7. Rebase #2 onto the chosen pin and land #12's admission fix into it.
8. Rebase #10, apply `coop_digest_hardening.patch`, demote the presentation
   fields from the digest.
9. Hold #4 until gates 3 and 4 close — it is the PR that switches rollback on.
10. Open a PR for `docs/remove-physical-device-validation` so gates 4–5 are not
    being rewritten by an unreviewed branch.

---

## 12. Not verified / not claimed

- No ROM, no Apple hardware: nothing here has been built, linked, run on a
  device, or soaked against a peer. **No device run exists anywhere in this
  repo's evidence.**
- CI **log bodies** were unavailable: the job-log REST endpoint returned 403
  (`Must have admin rights to Repository`) and the web log view is
  login-gated. The quoted compiler and argparse output comes from local
  reproduction at the same SHAs; only the per-job exit codes (2, 1, 1) are
  CI-side confirmations.
- The Phase 0 pin measurement is **not** done — §3 lists precisely what is
  missing and how to get it.
- The iOS-content claims in `files/ios-README.md` and
  `files/docs-IOS_ONLINE_COOP_ROLLBACK.md` come from static tree comparison; no
  archive or IPA has been built or installed here.
- `#19`'s claim that the package is built from the real Xcode archive product
  has not been proven — the earlier `ios-proof/` harness that was meant to
  demonstrate IPA packaging was never committed and cannot run.
