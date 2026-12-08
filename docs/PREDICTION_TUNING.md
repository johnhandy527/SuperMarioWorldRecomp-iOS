# Rollback prediction tuning

Status: **tuning specification; runtime adaptation is not yet implemented**.
This document defines the measurement and correctness contract for adapting
prediction runway. It deliberately does not claim performance gains before
the loopback and sweep harnesses have run against the pinned framework build.

## Goals

1. Keep the simulation running through ordinary RTT and jitter without
   needlessly waiting for a remote input row.
2. Reduce avoidable late-input corrections and repeated rollback episodes.
3. Never hide a broken or disconnected peer by allowing unbounded prediction.
4. Preserve deterministic per-tick input history so replay uses exactly the
   same local inputs and the corrected authoritative remote inputs.

## Terminology

- **D (input delay):** configured input scheduling offset, in simulation ticks.
- **P (prediction cap / runway):** maximum number of unconfirmed ticks the
  scheduler may invent ahead of confirmed remote input. This is a hard cap,
  not a target duration.
- **RTT:** round-trip estimate in milliseconds. Use the rollback driver's
  POST-derived RTT estimate when available; it is zero until a valid sample.
- **J95:** p95 excess remote-input arrival variation, in milliseconds, after
  subtracting the expected tick cadence. Measure it from timestamped input
  arrivals; do not infer jitter from RTT alone.
- **Prediction depth:** current simulation tick minus the confirmed-through
  tick, with peak and p50/p95 recorded separately.

## Adaptive runway policy

The runtime should compute a *target* P from observed network conditions,
then apply bounded, hysteretic changes. It must not change P on every sample.

1. Measure RTT and remote-input arrival variation over a rolling window. Keep
   RTT and jitter as separate values: a stable high RTT and a low-latency,
   highly variable link are different conditions.
2. Convert a conservative one-way network budget to ticks:
   `network_ticks = ceil((RTT / 2 + J95) / tick_duration_ms)`.
   The RTT/2 term is only an estimate for a roughly symmetric path; where
   directional timing is available, use the measured remote-to-local budget
   instead.
3. Compute `P_target = clamp(D + network_ticks + safety_ticks, P_min, P_max)`.
   Start with `safety_ticks = 2`, `P_min = 6`, and `P_max = 16` as
   experiment bounds, not universal performance claims. Sweep these values
   against the baseline before changing defaults.
4. Increase P only after the higher target persists for multiple measurement
   windows. Decrease P more slowly after a sustained quiet period. Use a
   small deadband and rate limit changes (at most one tick per control
   interval) to prevent oscillation.
5. Never raise P past available snapshot/history capacity. If the required
   runway exceeds P_max, report the condition and allow the existing bounded
   stall/degrade policy to act; do not silently grow memory or prediction.
6. Do not derive P from a single RTT sample, a transient spike, or a zero
   (not-yet-measured) RTT estimate. Until enough samples exist, retain the
   session-settled/default P.

The target formula is a starting experiment. Compare it against fixed P values
using the same seeded network traces. Select the smallest P that meets the
predeclared stall and correction targets; the largest P is not automatically
the best P.

## Avoiding unnecessary stalls

- Let the existing scheduler invent a missing remote row while the current
  prediction depth is below P and no session hold, disconnect, lockstep, or
  safety gate is active.
- Do not add a second wait-for-packet loop in the iOS host. A tick rejected by
  the framework admit call must not run guest simulation.
- Keep the invent grace and delay controller separate from P. Tune their
  effects independently so a lower stall count is not achieved merely by
  increasing input delay.
- Record every admission stall with tick, reason/tag, prediction depth,
  confirmed frontier, RTT, jitter, and duration. Distinguish cap exhaustion,
  missing input within grace, episode/rollback gates, and transport/session
  holds.
- Treat repeated cap exhaustion as evidence that the link budget exceeds the
  configured operating envelope, not as permission to remove the cap.

## Deterministic input-history contract

For every simulation tick and seat:

- Capture local input once at the normal live input boundary and assign it to
  that tick. Never poll UIKit, GameController, or wall-clock input during
  resimulation.
- Retain the exact local row and the remote row used by the original
  simulation, including tick, seat, sequence/provenance, and predicted versus
  authoritative status.
- A late authoritative row must create a correction against the row actually
  used. It must not mutate an already-consumed record in a way that erases
  evidence of the original prediction.
- Reconciliation must schedule replay from a snapshot before the earliest
  affected tick. Replay must consume the stored per-tick rows, replacing only
  the provisional remote prediction with the authoritative row.
- Keep corrections owed until a replay covering them completes. NACKs,
  aborts, timeouts, or a peer yielding an episode must not silently discard a
  correction.
- Snapshot restore and replay must preserve the input-history frontier and
  sequence identity. A replayed tick must not acquire a newly sampled local
  input or a different neutral/hold-last value.
- Confirmed-frame digests are compared only after all required peers have
  confirmed the frame. Predicted frames may differ transiently.

These are correctness invariants. A performance improvement that violates
any of them is a regression, even if it reduces stalls or episode counts.

## Measurement and tuning matrix

Run the same deterministic input script and network impairment seed for each
candidate. Include at least:

- clean loopback / 0 ms impairment;
- 60, 100, 200, and 300 ms RTT;
- low, medium, and burst jitter at each representative RTT;
- 1%, 3%, and 5% packet loss, plus burst loss;
- symmetric and asymmetric delay where the simulator supports it;
- reconnect and sustained-loss cases to verify the cap remains bounded.

For each peer and scenario record:

| Metric | Required summary |
|---|---|
| RTT | median, p95, maximum, sample count |
| Jitter | p50/p95 excess arrival variation, sample count |
| Prediction depth | p50, p95, maximum, time-at-cap |
| Episodes | initiated/followed/refused per minute; repeated episodes covering the same tick |
| Replay | total replay ticks, p95 replay span, replay ticks per second |
| Stalls | count, total duration, p95 duration, reason/tag |
| Input history | missing/duplicate sequence rows, corrections owed, corrections replayed, corrections lost (must be zero) |
| State forks | count, first tick, partition and both digests (must be zero) |

Keep raw per-peer logs with the impairment seed and exact D/P/snapshot/runway
settings. Do not combine the two peers' counters into one number until their
roles and units are clear.

## Acceptance gates

A candidate is accepted only when all of the following hold:

1. Zero state forks and zero lost/unreplayed corrections in every deterministic
   scenario.
2. Confirmed digests match the clean reference run driven by the same final
   input sequence.
3. No increase in stalls at clean/low-jitter conditions.
4. At each RTT/jitter tier, stall time and repeated episode frequency improve
   against the fixed-P baseline, or the tradeoff is explicitly justified by
   lower replay cost and remains within the project's latency budget.
5. Prediction depth never exceeds P; snapshot/history capacity is never
   overrun.
6. Fixed-P fallback remains available, and adaptation can be disabled for
   bisecting and regression diagnosis.

## Implementation boundary

The iOS host should continue to call the pinned `snes_netplay_*` facade.
The existing rollback driver owns admission, input history, reconciliation,
and replay. Do not implement a parallel predictor in UIKit or the game mod.
Before adding adaptive P, verify that the pinned `snesrecomp`, `recomp-net`,
and rollback-engine revisions expose the RTT and timing observations needed
for this policy. If jitter telemetry or a safe live P update is absent, add
that narrow measurement/API seam in the framework first; do not guess from
RTT or write through an unverified pointer.

The baseline is not yet measured. Therefore the initial bounds and formula
above are test candidates, not a claim that they are optimal.
