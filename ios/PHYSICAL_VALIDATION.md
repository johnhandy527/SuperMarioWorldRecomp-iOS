# Physical iPad validation gate

This checklist is a record of tests that must run on real hardware. Source-contract
checks and simulator builds do not satisfy it.

## Build and install

- [ ] Build the SuperMarioWorldCoopIPad target with the installed Xcode toolchain and a verified
      stock ROM supplied locally through ROM_PATH.
- [ ] Sign with the developer's Personal Team and a unique bundle identifier.
- [ ] Export a signed development IPA with `EXPORT_IPA=1` and confirm the
      archive/export completes without committing signing assets.
- [ ] Install and launch on the target iPad using devicectl.
- [ ] Confirm the app opens the ROM picker and rejects an incorrect ROM.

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
- [ ] Exercise leave, disconnect, lobby connection loss, and peer transport
      failure; confirm the UI reports the resulting state and releases the
      waiting-room barrier.

## Run record

Record the iPad model, iPadOS version, Xcode version, build commit, ROM identity
(SHA-256 only), transport, network conditions, test duration, and pass/fail
results. Do not attach or commit the ROM itself, signing assets, or credentials.
