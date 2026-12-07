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

From the repository root on a Mac with Xcode and CMake installed:

```sh
cmake -S . -B build-ios-xcode -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_TESTING=OFF \
  -DSNESRECOMP_ROOT="$PWD/snesrecomp" \
  -DSNESRECOMP_SELECTED_EXECUTABLE=SuperMarioWorldSNESRecomp \
  -DSNESRECOMP_GENERATED_DIR="$PWD/build-ios-xcode/generated" \
  -DSNESRECOMP_SETUP_HOST=ON \
  -DSNESRECOMP_BUILD_PROFILE=quick \
  -DSNESRECOMP_ENGINE_PATH=hle \
  -DFETCHCONTENT_BASE_DIR="$PWD/build-ios-xcode/_deps"
xcodebuild -list -project build-ios-xcode/SuperMarioWorldSNESRecomp.xcodeproj
xcodebuild -project build-ios-xcode/SuperMarioWorldSNESRecomp.xcodeproj \
  -scheme SMWRecompIOS -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -archivePath "$PWD/SMWRecompIOS.xcarchive" archive
```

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

The native app provides UIKit lifecycle handling, a CADisplayLink host loop,
document-based ROM selection, Metal presentation, AVAudioSession output,
touch/controller input, direct-IP TCP control, and an adapter to the
framework's RNet UDP and rollback facade. The network path is implemented in
source but still requires an Xcode build and physical two-iPad validation. No
verified online rollback session or physical-iPad run is claimed.

## Direct IP join (first transport milestone)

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
