# Native iOS / iPadOS host implementation

The desktop entry point and engine remain authoritative; the native iPadOS host is additive. The UIKit, Metal, input, audio, storage, and online-session source remains in this repository.

## Build policy: no Mac or Xcode

This project intentionally does not use Xcode, macOS build runners, or Apple desktop build machines. The repository's automated build and test workflow is portable and runs on Linux. It validates the shared C/C++ engine-facing code, deterministic frame contracts, lobby bridge, rollback/network impairment harnesses, and persistence tests.

The portable workflow does **not** compile the UIKit/Metal application bundle, create an iOS archive, sign an app, or produce an installable IPA. No setup-host or stub build is presented as a playable game. The native app source and CMake target are retained, but native iPadOS packaging is outside the no-Mac/no-Xcode build pipeline.

## Native app source

The native app source consists of:

- `ios/App/main.m` and the UIKit application delegate / game view controller.
- The CAMetalLayer renderer in `ios/Renderer/`.
- The SMW-specific iOS game descriptor in `src/ios/`.
- The framework's native iOS host loop and shared engine static-library integration.
- UIKit, Metal, QuartzCore, UniformTypeIdentifiers, AVFAudio, GameController, and Network framework integration.

The app bundle targets iPhone and iPad (device families 1 and 2). The existing desktop executable and build/package path remain unchanged.

## ROM and runtime requirements

The app does not bundle a ROM. The user selects a legally obtained ROM in the
document picker. The SMW descriptor verifies its identity before startup and
retains caller-owned ROM bytes for the lifetime of the process.

The descriptor accepts caller-owned ROM bytes and a filesystem path, boots
the registered `kSmwGameInfo` through the shared engine entry point,
enables the native two-player co-op runtime, and routes offline input masks
into `RtlRunFrame`. When netplay is active, it uses the framework's
admission/published-input/finish-frame path and reports transport stalls
without advancing simulation. It also registers the SMW rollback replay
callback and retains the existing extra-state save/load, snapshot identity,
and preflight hooks.

The current native app source includes UIKit lifecycle handling, a
`CADisplayLink` host loop, document-based ROM selection with ROM identity
verification, Metal frame presentation, on-screen SNES controls, two external
`GameController` seats, and AVAudioEngine output with interruption and route
recovery.

### Touchscreen and physical-controller input

The touch overlay exposes all 12 SNES controls (B, Y, Select, Start, four
directions, A, X, L, R). The P1/P2 selector routes the on-screen mask to either
co-op seat; simultaneous presses on different buttons are combined before the
next simulation frame. Touch cancellation and leaving a button release its bit,
and dragging back into a button re-presses it.

Two extended GameControllers can be assigned to P1 and P2. The D-pad and left
analog stick both map to the four SNES direction bits; the stick uses a 0.45
axis threshold to suppress drift. Face buttons, Menu/Options, and shoulder
buttons map to B/Y/A/X, Start/Select, and L/R respectively. Disconnect clears
that controller's seat so held buttons cannot remain stuck. Touch and physical
controller masks are OR-combined per seat by the iOS game descriptor.

The platform-neutral analog-stick mapping has a standalone C regression test:

```sh
cc -std=c11 -Isrc/ios test/ios/ios_input_mapping_test.c -o /tmp/ios-input-test
/tmp/ios-input-test
```

This test checks the dead zone, all four directions, diagonals, and preservation
of simultaneously held action buttons. It does not validate UIKit/GameController integration, controller pairing/disconnect, or in-game movement/jump/run behavior.

## iOS save location and lifecycle

Before the game host boots, the UIKit controller creates and enters:

```text
<app sandbox>/Library/Application Support/SuperMarioWorldRecomp/
```

All framework-relative save paths are rooted under that directory. For the
standard (non-IPS) title, the native co-op storage policy uses:

- Solo SRAM: `saves/save.srm`
- Two-player co-op SRAM: `saves/native-coop-v1/save.srm`
- Last selected roster: `saves/native-coop-v1/last-mode.txt`
- Unselected/pending roster state: `saves/native-coop-menu/`

The complete solo SRAM path is
`Library/Application Support/SuperMarioWorldRecomp/saves/save.srm` inside the
app container; the co-op path adds `native-coop-v1/`. Application Support
remains in the app sandbox and is included in normal device backups. The save
folder uses `NSFileProtectionCompleteUntilFirstUserAuthentication`.

Loading occurs during the existing `SmwCoopPrepareStorage` machine-ready
hook: the persisted roster selection chooses the SRAM namespace and the
shared runtime calls `RtlReadSram` before normal gameplay uses it. When the
app enters the background, the UIKit host first stops admitting simulation
frames, then copies the selected live SRAM image into the iOS storage queue
and waits for the writer to finish. The app repeats the flush before
termination and retries a failed flush on foreground resume. The storage
queue retains failed images for retry rather than silently dropping progress.

These changes establish the source-level path and lifecycle contract. The portable storage tests do not verify UIKit lifecycle behavior, actual app-container writes, or a running native game. Those runtime behaviors remain unverified.

## Multiplayer verification policy

A live two-device or two-iPad session is **not required** for development acceptance, regression testing, or release sign-off. Do not block completion on physical-device pairing, two-device LAN access, or a live session between separate iPads.

The required networking verification runs the Host and Join peers as **independent operating-system processes on one machine**. The test must exercise the real session protocol and UDP transport (not mocked bridge callbacks): establish Host/Join, exchange packets in both directions, inject delayed and reordered inputs, verify rollback/resynchronization, and compare deterministic state hashes after recovery. Record process logs and test results. Keep native iPadOS build/device behavior clearly labeled as unverified unless separately tested; this does not require two physical devices.

This policy changes the verification environment only. It does not remove or disable the iOS Host/Join UI, TCP control handshake, RNet UDP transport, rollback implementation, or two-seat gameplay support.

## Direct IP join (first transport milestone)

The native app also provides direct-IP TCP control and an adapter to the
framework's RNet UDP and rollback facade. The network path is implemented in source but has not been built or run as a native iPadOS app. No verified online rollback session is claimed.

The native app exposes a **Join Game** form with the initial host address `192.168.1.100` and port `24872`. The address and port remain editable. The client uses Apple's Network.framework TCP connection and a bounded, 10-second line-based control handshake:

- Client sends `SMWNET/2 JOIN\n`.
- Host replies `SMWNET/2 ACCEPT <8-hex-session-id>\n` or `SMWNET/2 REJECT <reason>\n`.

The app declares `NSLocalNetworkUsageDescription` for iOS local-network privacy. The TCP handshake is the control-plane gate. After the same compatible ROM has booted on both devices, the app starts the framework's direct-LAN UDP session on TCP port + 1 and uses the existing input admission and rollback path. A successful TCP handshake alone is not a verified online co-op session.

## Direct IP host listener

The **Host Game** control starts a single-peer TCP listener on the configured port (default `24872`) using Network.framework. It accepts the matching `SMWNET/2 JOIN` line and responds with `SMWNET/2 ACCEPT <8-hex-session-id>`. Additional peers are rejected as busy; malformed, oversized, and timed-out handshakes are rejected. The host can stop listening from the same control.

The TCP control connection stays open while the paired RNet UDP session carries gameplay inputs and rollback coordination. The host creates a fresh nonzero session ID during the TCP handshake, the client validates and stores it, and both peers configure RNet with that same ID. This binds UDP packets to the accepted TCP control session and prevents unrelated or stale LAN datagrams from joining a generic fixed-ID session. The UI distinguishes TCP acceptance from the later UDP-running state; only the latter confirms that the framework transport has connected.


## Network.framework TCP regression

The macOS workflow `.github/workflows/ios-networkframework.yml` compiles the actual Network.framework host and client classes, then launches Host and Join as separate processes three times. It verifies that the TCP v2 handshake returns the same nonzero session identifier to both peers. The iOS adapter passes that identifier into the RNet UDP configuration instead of using a fixed session ID.

This verifies the TCP control wrapper and its session-identity handoff only. It does not prove UDP gameplay packets through the SMW adapter, ROM-backed rollback, or a native iPadOS app build/install.

## Direct-IP UDP gameplay and rollback

After both devices complete the TCP control handshake and boot the same
compatible game, the iOS adapter starts the framework's RNet LAN session:
TCP port 24872 is paired with UDP port 24873. The host binds the UDP port and
accepts the first valid peer packet; the guest dials the host and uses an
ephemeral local UDP port. Host and guest are assigned simulation seats 0 and 1.
The iOS frame callback continues to use the framework's admission/published
input/finish-frame facade and the registered SMW rollback replay callback.
The UI reports when the UDP peer is running and whether rollback is active or
the framework has fallen back to delay-sync. This direct-IP path is LAN-only;
it does not provide internet NAT traversal.
