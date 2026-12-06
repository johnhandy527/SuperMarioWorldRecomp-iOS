# iOS implementation plan

**Target:** iPad Pro (Apple silicon), iPadOS 27.3, Xcode 27  
**Game repository:** `johnhandy527/SuperMarioWorldRecomp-iOS`  
**Framework gitlink:** `snesrecomp` at `635c5581204c82a959c193128c61ab6024c59338`  
**Branch:** `ios/native-host-bootstrap`

This plan is deliberately staged. It does not claim that an iOS app, IPA, renderer, audio path, or online session has been implemented or tested.

## Architecture finding

The game repository's `CMakeLists.txt` delegates platform setup to `snesrecomp_add_game()`. At the pinned framework revision:

- `cmake/SnesGame.cmake` creates a normal executable except on Android, links the common runner, adds SDL, and unconditionally invokes `snesrecomp_target_desktop_host()`.
- `runner/runner.cmake` implements that helper by adding `runner/src/desktop/host_main.c`, desktop config/post-mortem support, and the desktop OpenGL presenter. The mobile-specific branch is Android-only.
- The public host contract is `runner/src/desktop/host_main.h` (`SnesDesktopHostGame` and `snesrecomp_desktop_main()`). The game's `src/main.c` constructs this desktop descriptor and calls the desktop entry point.
- The game repository stores `snesrecomp` as a Git submodule at the exact revision above. A functional native iOS host therefore requires a change in a framework fork, followed by a gitlink update here. A source file added under the submodule path in this repository would not patch the framework checkout.

This is the first hard dependency to resolve. Do not disguise the desktop executable as an iOS app by changing only the CMake system name or bundle properties.

## Proposed two-repository change

### Framework fork (required for the actual host)

Create an iOS platform path alongside the existing desktop and Android hosts:

1. Add an iOS host contract and entry point, keeping the SNES core and game callbacks platform-neutral.
2. Separate common game/session initialization from desktop launcher/window code so the iOS host can reuse the engine without pulling in desktop-only UI.
3. Add an iOS app target/bundle and SDL/iOS integration only after validating the pinned SDL and renderer dependencies on device and simulator architectures.
4. Add an iOS presenter (prefer reusing the existing frame callback and SDL presentation path if its iOS backend is supported; otherwise implement a Metal presenter).
5. Add UIKit lifecycle and AVAudioSession handling at the host boundary. Pause simulation/audio on interruption or backgrounding; resume only after the app is active and the audio route is available.
6. Add an input bridge that samples the current multi-touch and GameController state at the deterministic emulation-frame boundary. Never mutate guest input asynchronously from UIKit callbacks.
7. Keep save data and imported content under the app's sandbox. Replace desktop message boxes/file dialogs with iOS-native flows.

### Game repository (this branch)

1. Point the `snesrecomp` gitlink at the iOS-capable framework fork/revision once that fork exists.
2. Split the current desktop-only `src/main.c` descriptor from the iOS host entry point without duplicating game-specific renderer, replay, co-op, or ROM identity logic.
3. Add the iOS app's Swift/Objective-C++ shell, app metadata, launch/orientation policy, and touch-controller UI.
4. Add an Xcode/iOS CI job that compiles a simulator target and an arm64 device target without embedding ROM data or signing secrets.
5. Keep the existing desktop build path unchanged.

## Delivery gates

| Gate | Required evidence | Not sufficient |
|---|---|---|
| A. Framework/toolchain | CMake configure and compile for iOS simulator and arm64 device; dependency list recorded | Xcode version output alone |
| B. App launch | App launches on the iPad and reaches a usable ROM-import screen | A simulator-only compile |
| C. Gameplay/presentation | User-selected ROM boots; stable frame presentation and correct orientation | Static splash screen |
| D. Input | Simultaneous touch controls and a connected physical controller produce frame-boundary input; connect/disconnect tested | UI buttons that do not reach the emulation input word |
| E. Lifecycle/audio | Background, foreground, audio interruption, route change, and repeated resume tests | App merely remains open |
| F. Persistence/package | SRAM/save-state writes survive termination; unsigned build installs with Personal Team signing; no ROM assets in package | An IPA artifact without device testing |
| G. Co-op/rollback | Two physical devices complete host/join, Mario/Luigi assignment, rollback correction, disconnect/rejoin, and extended soak tests | Manifest flags, replay recording, or a successful LAN handshake |

## Co-op and rollback sequencing

The game has an experimental native two-player simulation prototype, and the pinned framework contains a dedicated SNES rollback implementation whose own documentation calls it “landed, unsoaked.” Neither fact proves that this game's session is wired for stable online rollback.

Keep network play disabled in the first iOS milestone. Once local play, frame pacing, deterministic input, audio suppression during replay, and state serialization are verified, connect the game's co-op session to the framework rollback adapter and require two-device soak testing before advertising online co-op.

## ROM and signing constraints

- The player supplies their own supported ROM through an import/document-picker flow.
- Do not commit, upload, or package ROM images, extracted ROM-derived assets, or copyrighted game data.
- The initial local device build can use Xcode's Personal Team development signing; this does not provide TestFlight/App Store distribution and requires periodic re-signing.
- CI should remain unsigned unless a later, explicit release workflow is configured with the owner's signing assets.
