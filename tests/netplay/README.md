# Automated peer-trace validation

This directory contains a paired-peer telemetry trace validator. It is
intended for traces produced by deterministic tests, in-process peer instances,
or two local host processes connected through a controllable network
simulator. **Physical devices are not required.** The validator itself does
not simulate the game or network; it checks the evidence emitted by the test
harness or host.

## Test setup

1. Keep framework and game revisions pinned to recorded commit SHAs.
2. Build the portable host/test target. Use the documented iOS simulator build
   only for platform integration checks; no physical-device install is needed.
3. Start two logical peers using the same game content, ROM identity, enabled
   mods, protocol-compatible settings, and build identity.
4. Connect the peers through a deterministic network shim. The shim must be
   able to inject fixed delay, jitter, packet loss, reordering, burst loss,
   and disconnect/reconnect events. Use a fixed random seed for repeatability.
5. Enable structured netplay telemetry and save one JSONL trace per peer. Do
   not log ROM contents, credentials, or private network tokens.

## Repeatable automated scenarios

Run each scenario from a clean initial state and record the impairment seed
and configuration.

1. **Baseline:** Peer A hosts/creates a session; Peer B joins. Verify
   complementary player ownership, matching protocol/build identity, and
   matching initial digest.
2. **Simultaneous play:** Drive movement/jump inputs concurrently for at
   least 5 simulated minutes. Confirm each logical player responds to its
   assigned input stream.
3. **Delay and jitter:** Inject 50, 100, 150, and 250 ms one-way delay, then
   variable jitter. Record the impairment configuration and random seed.
4. **Packet loss:** Inject 1%, 3%, 5%, and 10% loss, plus burst-loss cases.
   Test both directions independently and together.
5. **Rollback:** Deliver late remote inputs under delay/loss. Require rollback
   and resimulation telemetry. At matching confirmed frames, both peers'
   state digests must agree. Compare impaired runs against a clean reference
   run driven by the same final per-frame input sequence.
6. **Snapshot restore:** Trigger snapshot/restore at a recorded frame. Verify
   restored state digest and execution position, then verify resimulation
   reaches the reference digest.
7. **Disconnect/reconnect:** Inject short and long network interruptions.
   Verify explicit disconnect/reconnect and state-resynchronization events,
   including timeout behavior.
8. **Hybrid input:** Test two local controllers on one host in local mode, and
   one local controller plus one simulated remote player. Reject a third
   logical player.
9. **Regression:** Repeat local two-controller play and confirm netplay
   changes do not break local input.

After each run, export both JSONL traces and run the validator. Retain failed
traces and the first divergent frame; never overwrite a mismatching digest
with a newly accepted baseline.

## Telemetry contract (JSON Lines)

Each line is one JSON object. Required events:

- `session_started`: `session_id`, `peer_id`, `local_player`,
  `remote_player`, `protocol_version`, `initial_digest`, `build_id`.
- `input_sampled`: `frame`, `player`, `buttons`, `sequence`,
  `predicted` (boolean).
- `state_digest`: `frame`, `digest`, `confirmed` (boolean).
- `rollback`: `from_frame`, `to_frame`, `depth`, `reason`.
- `resimulation_complete`: `from_frame`, `through_frame`,
  `resimulated_frames`.
- `snapshot_saved` / `snapshot_restored`: `frame`, `digest`,
  `snapshot_id`.
- `disconnect` / `reconnect`: `session_id`, `reason` or
  `resync_frame`, as applicable.

The validator compares matching **confirmed** frame digests only. Predicted
frames can differ transiently while peers await late inputs.


## Prediction-tuning telemetry

For runway-tuning runs, the harness must additionally emit timestamped
network and scheduler observations. At minimum include:

- `network_sample`: monotonic timestamp, RTT estimate, remote-input arrival
  interval, expected tick interval, and impairment direction/seed. This lets
  the analyzer calculate arrival jitter independently from RTT.
- `prediction_sample`: simulation tick, confirmed-through tick, current
  prediction depth, configured P, and whether the cap is exhausted.
- `admission_stall`: tick, stall tag/reason, prediction depth, confirmed
  frontier, RTT, jitter, and elapsed duration.
- `rollback_episode`: epoch, initiator/follower role, mismatch tick, load
  tick, replay target, outcome, and any refusal/abort reason.
- `input_history`: tick, seat, sequence, predicted/authoritative status,
  and correction/replay disposition. Do not log private input-device data.

Report RTT and jitter distributions, prediction-depth p50/p95/max and time at
cap, episode frequency and repeated coverage of the same tick, replay ticks,
stall count/duration by reason, outstanding/lost corrections, and state-fork
count/first partition. Corrections lost and state forks must both be zero.
Use the same deterministic input script and impairment seed for fixed-P and
adaptive-P comparisons. See [the prediction tuning specification](../../docs/PREDICTION_TUNING.md)
for the full matrix and acceptance gates.

## Run the validator

```sh
python3 tests/netplay/validate_peer_traces.py \
  artifacts/peer-a.jsonl artifacts/peer-b.jsonl --require-rollback
```

For a reconnect scenario:

```sh
python3 tests/netplay/validate_peer_traces.py \
  artifacts/peer-a.jsonl artifacts/peer-b.jsonl \
  --require-rollback --require-reconnect
```

Exit codes: 0 = checks passed, 1 = trace validation failed, 2 = input/JSON
error. A PASS means the supplied telemetry satisfies this validator; it does
not by itself prove that the native iOS target builds or that the session is
correct. The peer traces must come from the automated harness or local test
processes; no physical-device run is part of acceptance.
