# iOS / iPadOS host scaffold

This directory is reserved for the native Apple-platform host. The desktop
entry point and engine remain authoritative; iOS work must be additive.

Current status: **no Xcode project or iOS app target exists yet**. The checked-in
configuration files define the intended target settings, but they are not
active until a native app target is added and
`ios/Config/Development.xcconfig` is selected as that target's Base
Configuration in Xcode.

## Development build profile

The intended target is one universal iOS app for iPhone and iPad:

- `TARGETED_DEVICE_FAMILY = 1,2`
- `SUPPORTED_PLATFORMS = iphoneos iphonesimulator`
- `ARCHS = arm64`
- `SUPPORTS_MACCATALYST = NO`
- Automatic signing with the **Apple Development** identity.
- No committed Team ID, certificate, provisioning profile, or account data.
- The minimum iOS deployment version is intentionally unset until the shared
  engine and all selected dependencies have been audited for API availability.

Once the native app target exists, set `ios/Config/Development.xcconfig` as
its Base Configuration for the Debug/development configuration. Select your
Apple Account under Xcode Settings → Accounts, then choose your Personal Team
under the target's Signing & Capabilities. Replace the example bundle ID with
a globally unique identifier that you control. Xcode can manage the device
provisioning profile automatically.

For a local-only override, copy
`ios/Config/PersonalTeam.xcconfig.example` to
`ios/Config/PersonalTeam.xcconfig`, customize the bundle identifier, and
include it after `Development.xcconfig`. The real Team ID may be set locally
in that ignored file or selected in Xcode. Never commit it.

Personal Team signing is for direct development installs, not TestFlight or
App Store distribution. Apple Personal Team provisioning expires periodically;
rebuild and reinstall from Xcode when it expires.

## Build status and next step

This repository currently builds a desktop-oriented C/C++ executable through
CMake. The settings above do not create an iOS app bundle, launch screen,
native lifecycle, or IPA. The next required engineering step is to add the
UIKit/Metal host and Xcode app target, link the shared engine/game sources,
then build and test on a physical iPhone and iPad.

## Do not commit

- Apple ID credentials, Team IDs, certificates, private keys, or provisioning
  profiles.
- ROM images or extracted game data.
- Local signing xcconfigs, Xcode user state, DerivedData, or IPA archives.
