# Physical iPad validation gate

This checklist is a record of tests that must run on real hardware. Source-contract
checks and simulator builds do not satisfy it.

## Build and install

- [ ] Build the SuperMarioWorldCoopIPad target with Xcode 27 and a verified
      stock ROM supplied locally through ROM_PATH.
- [ ] Sign with the developer's Personal Team and a unique bundle identifier.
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

## Online session gate (blocked until the native lobby/backend is integrated)

- [ ] Create a room from the iPad UI and join it from a second device.
- [ ] Verify room identity, two player seats, ready state, and explicit start.
- [ ] Verify both peers enter the same level with matching initial state digest.
- [ ] Test Wi-Fi LAN and internet relay/ICE separately.
- [ ] Inject latency and packet loss; record rollback depth and resimulation count.
- [ ] Disconnect/reconnect and verify the session exits or recovers cleanly.
- [ ] Verify no speculative frame is presented and no replayed audio is emitted.

## Run record

Record the iPad model, iPadOS version, Xcode version, build commit, ROM identity
(SHA-256 only), transport, network conditions, test duration, and pass/fail
results. Do not attach or commit the ROM itself, signing assets, or credentials.
