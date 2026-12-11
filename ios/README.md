# Native iOS / iPadOS host implementation

The desktop entry point and engine remain authoritative; iOS work is additive.
The iOS application has a CMake `SMWRecompIOS` bundle target. On macOS,
CMake's Xcode generator creates the Xcode project and scheme alongside the
native game/runtime static-library target.

## App target

The Xcode app target consists of:

- `ios/App/main.m` and the UIKit application delegate / game view controller.
- The CAMetalLayer renderer in `ios/Renderer/`.
- The SMW-specific iOS game descriptor in `src/ios/`.
- The framework's native iOS host loop and shared engine static library.
- UIKit, Metal, QuartzCore, and UniformTypeIdentifiers framework linkage.

The app bundle targets iPhone and iPad (device families 1 and 2) and uses
iOS 14.0 as its minimum deployment target because the document picker uses
Uniform Type Identifiers. The desktop executable path is unchanged.

## Generate and build with Xcode

From the repository root on a Mac with Xcode and CMake installed, first generate the ROM-derived C translation units. This uses the pinned `snesrecomp` submodule and the verified original ROM; it does not patch or overwrite the supplied ROM:

```sh
ROM_PATH="/absolute/path/to/verified-super-mario-world.smc"
python3 snesrecomp/tools/build_game.py \
  --title "$PWD" \
  --rom "$ROM_PATH" \
  --build-dir "$PWD/build-ios-xcode" \
  --cache "$HOME/.cache/snesrecomp" \
  --generate-only

cmake -S . -B build-ios-xcode -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_TESTING=OFF \
  -DSNESRECOMP_ROOT="$PWD/snesrecomp" \
  -DSNESRECOMP_SELECTED_EXECUTABLE=SuperMarioWorldSNESRecomp \
  -DSNESRECOMP_GENERATED_DIR="$PWD/build-ios-xcode/generated" \
  -DSNESRECOMP_SETUP_HOST=OFF \
  -DSNESRECOMP_BUILD_PROFILE=quick \
  -DSNESRECOMP_ENGINE_PATH=hle \
  -DFETCHCONTENT_BASE_DIR="$PWD/build-ios-xcode/_deps"
xcodebuild -list -project build-ios-xcode/SuperMarioWorldSNESRecomp.xcodeproj
xcodebuild -project build-ios-xcode/SuperMarioWorldSNESRecomp.xcodeproj \
  -scheme SMWRecompIOS -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -archivePath "$PWD/SMWRecompIOS.xcarchive" archive
```

The generated directory must contain ROM-derived `.c` files and `funcs.h` before CMake configuration. `SNESRECOMP_SETUP_HOST=OFF` is intentional: configuration fails if generated code is absent, and setup-host stubs are not a playable fallback. This archive command does not by itself install or validate the app on a physical iPad.

For a local device archive, select your Apple Account's **Personal Team** in
Xcode Signing & Capabilities, replace the example bundle identifier with one
you control, and allow Xcode to manage signing. Do not commit your Team ID,
certificate, private key, provisioning profile, or local signing xcconfig.

## CI archive and IPA artifact

The `Xcode iOS app archive and unsigned IPA` workflow builds the app bundle
using the iOS SDK on a macOS runner and uploads the `.xcarchive` plus an
`.ipa`-formatted container. CI deliberately disables code signing because no
Apple account credentials or device provisioning profile are stored in the
repository. **That CI IPA is unsigned and is not installable as-is.** It is a
compile/archive artifact, not a signed release.

To produce an installable development IPA, open the generated Xcode project
locally, select your Personal Team, configure a unique bundle identifier, and
archive with signing enabled. Then use Xcode Organizer's Distribute App flow
for development export / direct device installation. A free Personal Team
profile is intended for development installs, not TestFlight or App Store
distribution, and expires periodically.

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
of simultaneously held action buttons. It does not replace the required
physical-iPad test of simultaneous touch, controller pairing/disconnect, and
in-game movement/jump/run behavior.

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

These changes establish the source-level path and lifecycle contract. A
successful generated-code Xcode archive, first-launch/save/relaunch test,
background/foreground save test, and physical-iPad validation are still
required before the save lifecycle or playable app can be called device
verified.

## Direct IP join (first transport milestone)

The native app also provides direct-IP TCP control and an adapter to the
framework's RNet UDP and rollback facade. The network path is implemented in
source but still requires an Xcode build and physical two-iPad validation. No
verified online rollback session or physical-iPad run is claimed.

The native app exposes a **Join Game** form with the initial host address `192.168.1.100` and port `24872`. The address and port remain editable. The client uses Apple's Network.framework TCP connection and a bounded, 10-second line-based control handshake:

- Client sends `SMWNET/1 JOIN\n`.
- Host replies `SMWNET/1 ACCEPT\n` or `SMWNET/1 REJECT <reason>\n`.

The app declares `NSLocalNetworkUsageDescription` for iOS local-network privacy. The TCP handshake is the control-plane gate. After the same compatible ROM has booted on both devices, the app starts the framework's direct-LAN UDP session on TCP port + 1 and uses the existing input admission and rollback path. A successful TCP handshake alone is not a verified online co-op session.

## Direct IP host listener

The **Host Game** control starts a single-peer TCP listener on the configured port (default `24872`) using Network.framework. It accepts the matching `SMWNET/1 JOIN` line and responds with `SMWNET/1 ACCEPT`. Additional peers are rejected as busy; malformed, oversized, and timed-out handshakes are rejected. The host can stop listening from the same control.

The TCP control connection stays open while the paired RNet UDP session carries gameplay inputs and rollback coordination. The UI distinguishes TCP acceptance from the later UDP-running state; only the latter confirms that the framework transport has connected.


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
