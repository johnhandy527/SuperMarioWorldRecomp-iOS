# iPadOS rollback telemetry and two-device trace validation

The native iOS build writes one JSON Lines trace per device into the app's
Documents directory. The framework owns the trace writer; the iOS game layer
adds the physical input events and the app provides the device role.

## Device procedure

1. Install the same build on both iPads.
2. Load the same supported ROM on both devices.
3. On the host iPad, choose **Host Game**.
4. On the guest iPad, enter the host address and choose **Join Game**.
5. Wait until each app reports that the UDP peer is connected. The trace records
   the negotiated execution mode (rollback or delay-sync fallback).
6. Play on both devices. Use touch controls or GameController; both sources
   are merged at the game input boundary.
7. Tap **Export Host Trace** on the host and **Export Guest Trace** on the guest.
   Use the iOS share sheet to save each JSONL file to Files or transfer it to
   the validation computer.

Expected filenames:

- `host-rollback-trace.jsonl`
- `guest-rollback-trace.jsonl`

Each event is a separate JSON object on one line. The trace schema is
`smw.rollback.trace.v1` (framework source revision `a424d840da783df2439416fae045a73a28b3a1ba`). It includes a unique peer ID (host/guest), session ID,
logical player ownership, protocol version, build ID, initial state digest,
monotonic timestamp, event sequence, local input samples, resolved/predicted
rows, rollback episode frame range/depth, resimulation range, confirmed-frame
watermark, and master/WRAM/APU/PPU digest partitions.

## Paired validator

Run from the repository root after copying both files into a local folder:

```sh
python3 tests/netplay/validate_two_device_run.py \
  /path/to/host-rollback-trace.jsonl \
  /path/to/guest-rollback-trace.jsonl
```

For a run that must prove rollback actually occurred, add
`--require-rollback`:

```sh
python3 tests/netplay/validate_two_device_run.py \
  /path/to/host-rollback-trace.jsonl \
  /path/to/guest-rollback-trace.jsonl \
  --require-rollback
```

The validator compares session identity, peer uniqueness, complementary P1/P2
ownership, initial digest/build agreement, and common confirmed-frame digests.
It also checks the rollback and resimulation frame ranges. A run that only
shows a connected UDP socket, or only produces predicted frames, is not proof
of synchronized rollback.

## Evidence boundary

The source changes add the trace writer and export action. The two files must
still be generated on the physical iPads. Do not substitute simulator logs,
synthetic traces, or a successful TCP handshake for device evidence. Retain
both original files unchanged with the validator output.
