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

The current native app source includes UIKit lifecycle handling, a
CADisplayLink host loop, document-based ROM selection with ROM identity
verification, Metal frame presentation, on-screen SNES controls, two external
GameController seats, and AVAudioEngine output with interruption and route
recovery. These are source-level implementations; they still require an
Xcode build and physical-iPad runtime validation. The persistent iOS save
location and save/restore behavior must also be verified against the actual
native host's writable application container before saves can be called
complete. Online rollback validation is not part of this project scope.
