# iOS / iPadOS host scaffold

This directory is reserved for the native Apple-platform host. The desktop
entry point and engine remain authoritative; iOS work must be additive.

The SMW-specific C descriptor now lives in `src/ios/smw_ios_game.c`. It
accepts caller-owned ROM bytes and a filesystem path, verifies the ROM identity,
boots the registered `kSmwGameInfo` through the shared engine entry point,
enables the native two-player co-op runtime, and routes offline input masks
into `RtlRunFrame`. In the co-op build, startup now mirrors desktop preparation:
it applies `assets/patches/smw_coop.ips` to a private copy of the verified stock
ROM before machine boot, then selects `saves/ips-coop` before co-op storage
preparation. The selected ROM buffer remains owned by the document-picker
caller; the patched allocation is retained for the machine lifetime.

Once a netplay session is started, the descriptor stages the local seat, uses
the framework's real admission/published-input/finish-frame path, and reports
transport stalls without advancing simulation. It also registers a complete
rollback replay callback that runs the SMW raster/IRQ pass with pixels
suppressed. The game's existing `state_save_extra`, `state_load_extra`,
snapshot identity and preflight hooks remain the source of truth for co-op
rollback state. The native app must call `smw_ios_game_configure()` with the
selected ROM before asking `snesrecomp_ios_game()` for the descriptor; the
descriptor intentionally returns NULL until a ROM is configured. The caller
must wait for `smw_ios_game_netplay_ready()` before starting a two-player
rollback session.

The IPS/save-root startup contract is checked by
`tools/test_ios_coop_startup.py` in the native co-op CI workflow. This is a
source-order/ownership regression check; a ROM-backed boot with the verified
ROM and packaged IPS asset is still required to validate the patch and save
files at runtime.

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
UIKit/Metal host and Xcode app target, connect its ROM document picker and
lifecycle to `smw_ios_game_configure()` and `snesrecomp_ios_host_start()`
(the current SDL callback entry has no ROM-picker integration and therefore
cannot launch the configured game by itself), then implement native
rendering/audio and the actual iOS netplay transport/session lifecycle before
building and testing on physical iPads.

## Do not commit

- Apple ID credentials, Team IDs, certificates, private keys, or provisioning
  profiles.
- ROM images or extracted game data.
- Local signing xcconfigs, Xcode user state, DerivedData, or IPA archives.
