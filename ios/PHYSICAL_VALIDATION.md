# Physical iPad validation gate

This checklist covers checks that require actual iPad hardware. Automated
rollback/netplay validation is a separate hosted-CI gate and does not require
two physical iPads or a live two-device Host/Join session.

## Build and install

- [ ] Build the SuperMarioWorldCoopIPad target with the installed Xcode toolchain and a verified
      stock ROM supplied locally through ROM_PATH.
- [ ] Sign with the developer's Personal Team and a unique bundle identifier.
- [ ] Export a signed development IPA with `EXPORT_IPA=1` and confirm the
      archive/export completes without committing signing assets.
- [ ] Install and launch on the target iPad using devicectl.
- [ ] Confirm the app opens the ROM picker and rejects an incorrect ROM.

## Native Metal graphics

- [ ] Confirm the app creates a Metal device, command queue, render pipeline, BGRA8 texture, and CAMetalLayer drawable.
- [ ] Confirm the ROM-backed 256x224 frame is uploaded and presented without the UIImage/CGImage software presentation path.
- [ ] Confirm nearest-neighbor scaling, correct aspect ratio, and no black/frozen frames during a 20-minute run.
- [ ] Background and foreground the app repeatedly; confirm Metal presentation resumes without a stale drawable or pipeline failure.

## Native audio

- [ ] Confirm music and sound effects are audible from the iPad speakers.
- [ ] Confirm audio plays through wired/USB and Bluetooth routes where supported.
- [ ] Confirm no crackling, underruns, pitch drift, or growing A/V latency over
      a 20-minute run.
- [ ] Confirm audio stops while the app is inactive and resumes after returning.
- [ ] Confirm an incoming audio interruption does not crash the app or leave
      the audio unit permanently stopped.

## Local input and lifecycle

- [ ] Confirm both touch-control banks work independently.
- [ ] Confirm simultaneous touch and external-controller input is merged.
- [ ] Connect two supported extended gamepads and verify the seat mapping.
- [ ] Disconnect/reconnect each controller and verify the released seat clears.
- [ ] Background and foreground the app; verify simulation pauses and resumes.

## SRAM restart persistence

- [ ] Start a ROM-backed game, write a known in-game SRAM value, and wait for the save queue to flush.
- [ ] Background the app and confirm the save flush completes before suspension.
- [ ] Force-quit the app, relaunch it, load the same co-op roster, and verify the exact saved value is restored.
- [ ] Repeat with a failed/temporarily unavailable save destination and confirm the queued image is retained and retried; no silent data loss is acceptable.

## Lobby and session integration

- [ ] Connect to the configured lobby service and confirm connecting, ready,
      and disconnected states are reported accurately.
- [ ] Create a room, refresh the room list, join by room ID, and handle a
      password-protected room.
- [ ] Confirm member names, seats, and readiness are reflected in the UIKit UI.
- [ ] Confirm readiness changes are sent through the shared lobby client and
      the host start action is disabled until the backend reports all ready.
- [ ] Confirm the launch payload is consumed by the bridge and translated into
      the shared netplay configuration.
- [ ] Confirm the game simulation remains paused in the waiting room and
      resumes only after the shared backend starts the session.
- [ ] Exercise leave, lobby connection loss, and local lifecycle transitions;
      confirm the UI reports the resulting state and releases the waiting-room
      barrier.

## Rollback/netplay acceptance (hosted CI; no physical device pair)

The required rollback gate is the automated framework test suite run by
`.github/workflows/native-coop.yml` and
`.github/workflows/hosted-ipados.yml`. It builds the shared
`recomp-net` test harness and runs multi-process peers over simulated UDP
loopback links. The suite injects latency, jitter, packet loss, pause/resume,
seat loss, and state-transfer faults.

- [ ] Hosted CI passes `python3 tools/test_net_impairment.py`.
- [ ] The rollback driver passes the `incremental-rtt200`, `mixed-rtt60`,
      `4seat-loss2`, `hold`, and `drain-one-side-rtt200` scenarios.
- [ ] Rollback episode, state replay, and session state-transfer fault tests pass.
- [ ] Hosted CI passes `python3 tests/netplay/test_replay_samples.py`, which
      checks exact saved input-sample comparisons.
- [ ] Hosted CI passes the co-op state, storage, lobby/host source-contract,
      and lifecycle regression tests.

These tests exercise the shared framework's multi-process rollback/network
harness (including its deterministic test engine). They do not claim to be a
ROM-backed, end-to-end test of the iOS UIKit lobby bridge. No two physical
iPads, live Host/Join session, or device-to-device rollback run is required
for project acceptance.

## Run record

For physical iPad checks, record the iPad model, iPadOS version, Xcode version,
build commit, ROM identity (SHA-256 only), test duration, and pass/fail
results. Do not attach or commit the ROM itself, signing assets, or credentials.
