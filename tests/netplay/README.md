# Two-device online multiplayer validation

This directory contains a paired-device **telemetry trace validator** and the
repeatable physical-device procedure. It does not simulate the game or network;
the native host must emit the events below before a run can be certified.

## Build and device preparation

1. Keep the framework branch `ios/native-host-scaffold` and game branch
   `ios/online-coop-rollback-scaffold` at recorded commit SHAs. Do not merge
   either draft PR for validation.
2. Build the iOS target using the repository's documented Xcode/CMake workflow.
   Record the Xcode version, SDK, device model, iPadOS version, build ID, and
   both repository SHAs.
3. Install the same build on two physical iPads. Use the same game content,
   ROM identity, enabled mods, and protocol-compatible settings.
4. Enable structured netplay telemetry on both devices. Save one JSONL trace
   per device. Do not log ROM contents, credentials, or private network tokens.

## Repeatable run sequence

For each run, clear the prior trace and use a fresh session ID.

1. **Baseline:** Device A hosts/creates a session; Device B joins. Verify the
   session-start records show complementary player ownership (player 1 and
   player 2), matching protocol/build identity, and matching initial digest.
2. **Simultaneous play:** Both players hold and release movement/jump inputs
   concurrently for at least 5 minutes. Confirm Mario and Luigi respond to
   their assigned local/remote inputs.
3. **Delay and jitter:** Repeat with controlled one-way delay of 50, 100, 150,
   and 250 ms, then variable jitter. Record the actual impairment configuration.
4. **Packet loss:** Repeat at 1%, 3%, 5%, and 10% loss, then a short burst-loss
   case. Test both directions; do not infer bidirectional behavior from one
   direction.
5. **Rollback:** Cause late remote inputs under delay/loss. Require rollback
   and resimulation telemetry. At matching confirmed frames, both peers'
   state digests must agree. Compare a delayed run against a clean reference
   run driven by the same final per-frame input sequence.
6. **Snapshot restore:** Trigger a snapshot/restore test at a recorded frame.
   Verify the restored state digest and execution position, then verify
   resimulation reaches the reference digest. Device-only snapshots are not
   sufficient for the whole-program beam-frame driver.
7. **Disconnect/reconnect:** Interrupt one device's network, restore it, and
   verify explicit disconnect/reconnect and state-resynchronization events.
   Repeat with a longer interruption that exceeds the configured timeout.
8. **Hybrid input:** Test two local controllers on one device in local mode.
   Separately test one local controller plus one remote player. The current
   two-player game must not silently accept a third logical player.
9. **Regression:** Repeat a short local two-controller session and confirm
   online testing did not break local input.

After each run, export both JSONL traces and run the validator. Retain failed
traces and the first divergent frame; do not overwrite a mismatching digest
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

## Corrected saved-replay sample comparison

The replay format stores the actual packed two-player inputs in ordered
`I <frame> <packed-input> ...` records. After a rollback-corrected run, export
its saved `.replay` file and compare it with a clean reference run driven by
the same final input sequence. This checks the saved samples themselves, not
only a timer or final state digest:

```sh
python3 tests/netplay/compare_replay_samples.py \
  artifacts/clean-reference.replay artifacts/rollback-corrected.replay
```

The checker validates replay identity and exact ordered sample payloads,
including settings appended to each input record. A missing or changed sample
fails. Its portable unit test is:

```sh
python3 tests/netplay/test_replay_samples.py
```

## Run the validator

```sh
python3 tests/netplay/validate_two_device_run.py \
  artifacts/device-a.jsonl artifacts/device-b.jsonl --require-rollback
```

For a reconnect run:

```sh
python3 tests/netplay/validate_two_device_run.py \
  artifacts/device-a.jsonl artifacts/device-b.jsonl \
  --require-rollback --require-reconnect
```

Exit codes: 0 = checks passed, 1 = trace validation failed, 2 = input/JSON
error. A PASS means the supplied telemetry satisfies this validator; it is not
by itself proof that the native iOS target builds or that the session is
correct. The two-device run must be executed on physical hardware.
