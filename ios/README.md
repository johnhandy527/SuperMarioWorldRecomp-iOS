# Native iOS / iPadOS host implementation (in progress)

This directory is reserved for the native Apple-platform host. The desktop
entry point and engine remain authoritative; iOS work must be additive.

The SMW-specific C descriptor now lives in `src/ios/smw_ios_game.c`. It
accepts caller-owned ROM bytes and a filesystem path, verifies the ROM identity,
boots the registered `kSmwGameInfo` through the shared engine entry point,
enables the native two-player co-op runtime, and routes offline input masks
into `RtlRunFrame`. Once a netplay session is started, it stages the local
seat, uses the framework's real admission/published-input/finish-frame path,
and reports transport stalls without advancing simulation. It also registers
a complete rollback replay callback that runs the SMW raster/IRQ pass with
pixels suppressed. The game's existing
`state_save_extra`, `state_load_extra`, snapshot identity and preflight hooks
remain the source of truth for co-op rollback state. The native app must call `smw_ios_game_configure()` with the selected ROM before
asking `snesrecomp_ios_game()` for the descriptor; the descriptor intentionally
returns NULL until a ROM is configured. The caller must wait for
`smw_ios_game_netplay_ready()` before starting a two-player rollback session.

The native source layer now includes:
- A UIKit application delegate and game view controller.
- Foreground/background lifecycle notifications wired to the shared iOS host's active state.
- A document picker that reads a user-selected ROM into stable caller-owned memory and configures the SMW descriptor.
- A CADisplayLink-driven host loop, with simulation stalls kept distinct from fatal frame errors.
- A CAMetalLayer presenter that uploads the completed PPU BGRA frame, uses nearest-neighbor sampling, and aspect-fits the 256x224 image.
- A renderer callback connected to the SMW descriptor only on iOS builds; desktop builds do not link the Metal implementation.

**Build limitation:** the repository still has no Xcode project/workspace or iOS app target. These source files are not yet compiled into an app, and the app's native target must link the game/framework objects plus UIKit, Metal, and QuartzCore. The minimum deployment version and engine API availability still need an audit. No iOS compile, simulator launch, IPA, or device test is claimed.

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
native lifecycle, or IPA. The next required engineering step is to create the actual Xcode app target and link these native sources with the iOS game/framework build, then implement native audio and the iOS netplay transport/session lifecycle before building and testing on physical iPads.

## Do not commit

- Apple ID credentials, Team IDs, certificates, private keys, or provisioning
  profiles.
- ROM images or extracted game data.
- Local signing xcconfigs, Xcode user state, DerivedData, or IPA archives.
