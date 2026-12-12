# Automated rollback and netplay validation

Rollback acceptance is automated in hosted CI. It does **not** require two
physical iPads, a live device-to-device Host/Join session, or manual network
impairment setup.

## Required hosted test suite

Both `.github/workflows/native-coop.yml` and
`.github/workflows/hosted-ipados.yml` run:

```sh
git -C snesrecomp submodule update --init lib/recomp-net
python3 tools/test_net_impairment.py
python3 tests/netplay/test_replay_samples.py
```

`test_net_impairment.py` builds the shared `recomp-net` multi-process
rollback test harness. Its peers exchange real UDP loopback datagrams through
the framework's receive-side impairment simulator. The scenarios cover:

- `incremental-rtt200`: 100 ms one-way latency per peer, jitter, and forced
  mispredicts to exercise late-input rollback and resimulation.
- `mixed-rtt60`: mixed round-trip timing and jitter.
- `4seat-loss2`: simulated packet loss across four seats.
- `hold` and `drain-one-side-rtt200`: pause/resume and one-sided drain.
- `rollback_episode_test`: rollback episode regression.
- `state_replay_test`: hard-resync and epoch-reset behavior.
- `session_state_test`: state-transfer loss, reordering, missing chunks/acks,
  and seat-vanish recovery.

The rollback driver grades per-tick state digests across separate processes
using the framework's deterministic test engine. These are shared-framework
netplay tests, not a ROM-backed execution of the SMW game or a full end-to-end
test of the iOS UIKit lobby bridge. Keep that boundary explicit in reports.

## Saved rollback replay samples

The replay comparator checks the actual packed two-player inputs in ordered
`I <frame> <packed-input> ...` records. It verifies replay identity and exact
ordered sample payloads, including settings appended to each input record.
A missing or changed sample fails.

Run the portable comparator regression:

```sh
python3 tests/netplay/test_replay_samples.py
```

Compare two captured replay files when available:

```sh
python3 tests/netplay/compare_replay_samples.py \
  artifacts/clean-reference.replay artifacts/rollback-corrected.replay
```

## Optional telemetry trace validator

`validate_two_device_run.py` is retained as an optional diagnostic tool for
validating two externally supplied JSONL peer traces. It is not a required
acceptance step and does not generate peers, simulate networking, or replace
the hosted rollback test suite.

```sh
python3 tests/netplay/validate_two_device_run.py \
  artifacts/peer-a.jsonl artifacts/peer-b.jsonl --require-rollback
```

The validator compares matching confirmed-frame digests, checks complementary
player ownership and session identity, and can require rollback/resimulation
or disconnect/reconnect events. A PASS only validates the supplied traces;
it is not proof of an iOS build or ROM-backed SMW session.
