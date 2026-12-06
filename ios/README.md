# iPadOS host scaffold

This directory is reserved for the native iPadOS host. The desktop entry point
and engine remain authoritative; iOS work must be additive.

Current status: no Xcode project or iOS host target is present yet. See
[the integration plan](../docs/IOS_ONLINE_COOP_ROLLBACK.md) before adding
source files or changing the shared CMake target.

## Development signing

1. Open the project in Xcode on the Mac used to build the app.
2. Add the Apple Account under Xcode Settings → Accounts.
3. Select the app target → Signing & Capabilities.
4. Enable Automatically manage signing.
5. Select the account's **Personal Team**.
6. Replace the example bundle identifier with a unique identifier.
7. Connect the iPad and select it as the run destination.

The example at `Config/PersonalTeam.xcconfig.example` is a starting point,
not a complete Xcode project configuration. Copy it to a local
`PersonalTeam.xcconfig`, set the bundle identifier, and add the real Team ID
only in that local file or through Xcode. The local file must remain untracked.

Personal Team provisioning is temporary: Apple currently documents 7-day
expiry for Personal Team App IDs, devices, and provisioning profiles. Rebuild
and reinstall from Xcode when the profile expires. This does not provide
TestFlight or App Store distribution.

## Do not commit

- Apple ID credentials, Team IDs, certificates, private keys, or provisioning
  profiles.
- ROM images or extracted game data.
- Local signing xcconfigs, Xcode user state, DerivedData, or IPA archives.
