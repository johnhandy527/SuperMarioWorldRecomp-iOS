<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:998cd40c816b5735c491cc2eabdc7250cbc7ebcacc2a62d1d31fcaeed6812094 -->

# iOS / iPadOS host

`SMWHost.xcodeproj` defines a universal UIKit app target using the co-op session serializer, the framework joypad code, and title viewport calculations. The app is a diagnostic foundation: it cannot load a ROM, run the game, or connect online. The desktop game build remains separate.

<!-- /coderabbit-ai-generated:v1 -->

## Development build profile

The intended target is one universal iOS app for iPhone and iPad:

- `TARGETED_DEVICE_FAMILY = 1,2`
- `SUPPORTED_PLATFORMS = iphoneos iphonesimulator`
<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:a2888745bbf44458b0df25840c54ebd69767048eba882fc93329dc5ac4f2d92b -->

- Architectures use Xcode SDK defaults, including simulator support.

<!-- /coderabbit-ai-generated:v1 -->
- `SUPPORTS_MACCATALYST = NO`
- Automatic signing with the **Apple Development** identity.
- No committed Team ID, certificate, provisioning profile, or account data.
<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:51be8352fa997c8d4b7475c2c3842d318d150a1b2f75bb3ca96cc032277d0fbb -->

- The diagnostic target requires iOS 13. This does not establish the game engine's deployment target.

<!-- /coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:64c777afe50363586d196f90a0112b380b3e3165cccd9792aec4d38abc664260 -->

The target uses `ios/Config/Development.xcconfig`. To install on a device, select your Apple Account in Xcode and a development team under Signing & Capabilities. Set a unique bundle identifier. Xcode can manage the provisioning profile.

<!-- /coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:ab5d09c16504a151d2f92ff1e2758d8cdbb75979a16ec4a413f38201f2b8dc0f -->

For a local override, copy `ios/Config/PersonalTeam.xcconfig.example` to `ios/Config/PersonalTeam.xcconfig` and customize the bundle identifier.

<!-- /coderabbit-ai-generated:v1 -->
<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:d5be5b5f25c2e78bd2236ce5a63adca5bf0d1e0339eb32def97d907064d764dc -->

`Development.xcconfig` includes this ignored file when present. Set the team locally there or in Xcode. Never commit it.

<!-- /coderabbit-ai-generated:v1 -->

Personal Team signing is for direct development installs, not TestFlight or
App Store distribution. Apple Personal Team provisioning expires periodically;
rebuild and reinstall from Xcode when it expires.

## Build status and next step

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:a040ae86d4050ae8114589e526b6d8aea933c5e0eb13a00fac0f73030b167702 -->

Initialize the framework submodule, then build the simulator app on a Mac with Xcode:

```sh
git submodule update --init snesrecomp
xcodebuild -project ios/SMWHost.xcodeproj -target SMWHost -configuration Debug \
  -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build
```

Run `python3 tools/test_ios_host.py` to test the portable components without a ROM. The workflow `.github/workflows/ios-host.yml` also builds the unsigned simulator target. Neither the app nor workflow has been verified with Xcode in the Linux sandbox.

A playable app still needs the game runtime and generated code, content import, rendering, input, audio, lifecycle and persistence. Network and rollback integration require the correctness gates in `docs/IOS_ONLINE_COOP_ROLLBACK.md` and device tests.

<!-- /coderabbit-ai-generated:v1 -->

## Do not commit

- Apple ID credentials, Team IDs, certificates, private keys, or provisioning
  profiles.
- ROM images or extracted game data.
- Local signing xcconfigs, Xcode user state, DerivedData, or IPA archives.
