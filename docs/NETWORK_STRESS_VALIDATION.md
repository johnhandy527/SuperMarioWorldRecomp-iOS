# Network-stress validation matrix

Status: **validation specification; no stress run or audio capture is claimed**.
This plan defines repeatable acceptance for LAN and impaired transports. Internet
relay is a separate capability gate: the current direct-IP UDP path is LAN-only
and must not be labelled relay-tested or Internet-ready.

## Preconditions and run identity

For every run, record:

- game, iOS fork, `snesrecomp`, and `rbengine` commit SHAs;
- ROM/content identity, mod set, protocol version, build configuration, and
  logical player/seat assignment;
- test seed, transport type, network impairment profile, duration, and peer
  clock/tick origin;
- audio output format (sample rate, channel count, sample format), audio
  backend, and whether samples came from a deterministic test sink or a
  captured device loopback.

Run two logical peers with the same build/content and scripted per-frame
inputs. Prefer two in-process instances or two local host processes connected
through a deterministic network shim. Build from the pinned source revision;
do not require a prebuilt Linux game binary.

## Transport and impairment matrix

Each cell starts from a clean session and runs the same scripted input corpus.
Use fixed seeds and run each stochastic profile at least three times.

| Profile | Injection / setup | Required observations |
|---|---|---|
| Clean baseline | Same-host loopback, no impairment | Handshake, input ownership, confirmed digests, audio reference |
| LAN | Two hosts on one LAN; direct-IP UDP | Establishment, sustained input exchange, confirmed digest equality |
| Fixed latency | 50, 100, 150, 250 ms one-way delay, symmetric and asymmetric | RTT, prediction depth, rollback episodes/depth, replay ticks, stalls |
| Jitter | 0–25 ms and 0–60 ms bounded jitter; seeded distribution | p50/p95/p99 RTT and jitter, prediction stability, no oscillation-induced forks |
| Random loss | 1%, 3%, 5%, 10%, each direction separately and bidirectionally | Recovery, retransmit/transport behavior if applicable, rollback/stalls, digest equality |
| Burst loss | Seeded bursts of 3, 5, 10, and 30 consecutive datagrams | Recovery after burst, no permanent divergence, explicit timeout if unrecoverable |
| Reordering/duplication | Reorder and duplicate a bounded fraction of datagrams | Sequence handling, no double-applied input, matching confirmed state |
| Combined | 100/200 ms delay + jitter + 3/5% loss | Sustained play and recovery under compound impairment |
| Disconnect | Short and long blackouts, then reconnect | Explicit disconnect/reconnect, documented resync policy, digest convergence or clean abort |
| Internet relay | Two peers on separate networks behind NAT, forced through an actual relay endpoint | Relay allocation/routing, authentication, connection lifecycle, confirmed digests, audio |

For each profile, run a short smoke test and a 10-minute soak. Add a 30-minute
soak for the clean, LAN, and representative combined-impairment profiles.
Record failures and preserve both peer traces plus the impairment seed.

### Internet relay gate

Do not substitute direct public-IP connectivity, port forwarding, VPN, or a
LAN test for relay validation. The iOS PR #4 direct-IP transport is not an
Internet NAT-traversal or relay implementation. Before this matrix row can
run, the product must have a selected and implemented relay-capable transport
(for example, an authenticated relay service or a supported ICE/TURN path),
documented endpoint/configuration, and a test environment with two independent
NATed networks. If those prerequisites are absent, mark the row **BLOCKED —
relay transport not implemented/configured**, not PASS.

## Deterministic game-state correctness

1. Generate a clean reference run from a canonical initial state and the final
   per-frame input sequence for both players.
2. For each impaired run, compare only matching confirmed frame checkpoints;
   transient predicted-frame differences are expected before late input is
   reconciled.
3. Require identical confirmed state digests between peers and against the
   clean reference at every shared confirmed frame. Include game-specific
   co-op sidecar state in the digest domain.
4. Require zero state forks, zero lost/unreplayed corrections, zero snapshot
   restore failures, and no unexplained confirmed-frame gaps.
5. Exercise rollback across representative gameplay transitions: pickup/
   arbitration, death and recovery, mount ownership, room transitions, and
   save-state boundaries.
6. Preserve the first divergent frame and both traces. Never regenerate or
   overwrite the reference baseline to make a failing run pass.

The existing `validate_peer_traces.py` checks peer metadata, complementary
player ownership, and equality at shared confirmed digest frames. It is a
trace checker, not a simulator, and does not yet establish audio correctness
or compare an impaired run to a clean reference. Extend it or add a companion
validator for the additional gates above before treating this matrix as
automated acceptance.

## Audio correctness

Audio is a separate correctness surface; matching game-state digests alone
does not prove correct sound output.

### Deterministic audio-sink test

Add a test sink at the host audio submission boundary that records PCM blocks
and their associated emulation frame/sample range without depending on a
physical speaker. For the clean reference and every impaired run:

- Compare PCM byte-for-byte after aligning to the same confirmed emulation
  timeline and accounting only for explicitly documented output resampling.
- Require rollback replay to submit no duplicate or speculative PCM. Audio
  from discarded predicted timelines must be suppressed; the corrected live
  timeline must be emitted exactly once.
- Check for missing, duplicated, reordered, clipped, or non-finite samples;
  unexpected format/channel changes; and discontinuities at rollback,
  stall, pause, and reconnect boundaries.
- Record submitted frames/samples, queue depth, underruns, overruns, dropped
  blocks, and discontinuity count. Require zero duplicate blocks and zero
  unexplained drops/underruns in the deterministic sink test.

If the runtime intentionally uses a nondeterministic resampler or device
clock, compare the canonical pre-device PCM stream exactly and separately
measure the post-resampler/device output for continuity and underruns.

### Device-output smoke test

Where an iOS simulator or device audio capture path is available, run a
short listening/capture smoke test after automated sink tests pass. Verify
audible output, correct channel routing, no repeated effects during rollback,
no long silence during network stalls, and clean resume after reconnect.
Record this as a platform integration check, not a substitute for deterministic
PCM validation.

## Required telemetry and report

Per peer and per run, report:

- transport/profile/seed and connection transitions;
- RTT and jitter distributions, packet loss/reorder/duplication counts;
- prediction depth distribution, rollback episode count/depth, replay ticks,
  stall count/duration, and state-fork count;
- shared confirmed digest checkpoint count, first mismatch frame, and
  snapshot save/restore failures;
- audio PCM comparison result, submitted sample count, duplicate/drop/
  underrun/overrun/discontinuity counts;
- run duration, simulated frames, and whether the run ended normally,
  recovered, or aborted.

A PASS requires every applicable state and audio gate to pass. A transport
that is not implemented or cannot be provisioned is BLOCKED, never PASS.
Keep raw traces and audio-test summaries as CI artifacts. Do not check ROMs,
captured private audio, credentials, relay secrets, or user network addresses
into the repository.
