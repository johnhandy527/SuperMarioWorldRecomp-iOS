# The iOS app target from the fork, and the builder

I can't build an IPA here: that needs macOS, Xcode 26.6 and the iOS SDK. So
this directory answers the question that actually decides whether the IPA is
worth building — **what does the artifact do when you run it?**

Short answer: **nothing visible.** The workflow archives a
`SNESRECOMP_SETUP_HOST` build, and a setup host compiles `RunOneFrameOfGame()`
and `SmwDrawPpuFrame()` as empty stub bodies. The app boots, presents an empty
Metal layer, and every game frame is a no-op.

## Proof

`sh proof_run.sh` compiles the fork's real `src/ios/smw_ios_game.c`
(`ios/native-lifecycle-renderer@8f67231`, same descriptor as the IPA branch)
against a transcription of snesrecomp's `runner/src/ios/ios_host.h`, twice:

| Variant | `run_frame` result | raster passes |
|---|---|---|
| ROM-backed `RtlGameInfo` (what a locally generated app would link) | `0` (ADVANCED) | **2** |
| `SNESRECOMP_SETUP_HOST` (what the workflow compiles) | `0` (ADVANCED) | **0** |

Both report "frame advanced". Only the ROM-backed one actually draws. That is
the whole bug: the frame counter moves, the screen stays blank, and nothing
fails.

## Why the workflow cannot build a real one

`cmake/SnesGame.cmake` reads one `.c`-emitting directory, `SNESRECOMP_GENERATED_DIR`,
and nothing else:

```cmake
snesrecomp_target_generated_code(${target} "${GAME_GENERATED_DIR}")
```

`tools/build_game.py` compiles the recompiled output from
`<build-dir>/generated/` and generates it only for the player's own ROM. The
workflow points `SNESRECOMP_GENERATED_DIR` at
`$GITHUB_WORKSPACE/build-ios-xcode/generated` — inside the build tree,
demonstrably empty — and sets `-DSNESRECOMP_SETUP_HOST=ON` so the empty
directory is accepted (without the flag, `runner.cmake` makes it a hard
configure error). Repo-generated code can never go in: the ROM and its output
are not in Git, by policy.

The `SMW_IOS_TITLE_SOURCES` setup-host branch is therefore the branch that
ships: it drops `src/smw_00.c`, `src/smw_rtl.c`, the Falcon combat/presentation
units and the plugin, and adds `src/smw_setup_host_stubs.c`.

## What a real build looks like

Two phases, and only the second produces something playable.

**Phase A — player-independent shell (`--generate-only`).**

```sh
python3 snesrecomp/tools/build_game.py \
  --title . --rom /path/to/smw.sfc --build-dir ../smw-ios --cache ../cache \
  --generate-only

cmake -S . -B ../smw-ios/xcode -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DSNESRECOMP_ROOT="$PWD/snesrecomp" \
  -DSNESRECOMP_SELECTED_EXECUTABLE=SuperMarioWorldSNESRecomp \
  -DSNESRECOMP_GENERATED_DIR="$PWD/../smw-ios/generated" \
  -DSNESRECOMP_BUILD_PROFILE=quick -DSNESRECOMP_ENGINE_PATH=hle \
  -DFETCHCONTENT_BASE_DIR="$PWD/../smw-ios/_deps"

xcodebuild -project ../smw-ios/xcode/SuperMarioWorldSNESRecomp.xcodeproj \
  -scheme SMWRecompIOS -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -archivePath ../smw-ios/SMWRecompIOS.xcarchive archive
```

Note `--rom` is still required: `build_game.py` hashes it for the generation
key and `regen_project.py` refuses to run without one. Only the *output*
stays local.

**Phase B — on the device.** Nothing in the repository runs `v2_emit` on iOS,
so the shipped shell cannot become a playable app by itself. A real iOS title
would have to either (a) run the recompiler on device after the player picks a
ROM, which means shipping the Rust recompiler and `tools/` as an iOS target and
compiling the emitted C into a loadable static image — the thing iOS makes
hard and the project has not done — or (b) ship a per-ROM prebuilt app, which
the licence policy forbids (no ROM-derived data in Git, no redistribution).
That is the open engineering question, not a packaging detail.

## Other things the archive does not do

- **No signing.** `CODE_SIGNING_ALLOWED=NO`; the upload is an unsigned
  `.xcarchive` plus an `.ipa` that is not installable as-is.
- **No ROM identity check.** `SNESRECOMP_ROM_EXPECTED_SHA256` is a compile
  definition, so it is empty in a repo build; `snes_rom_identity_check_image`
  treats an empty expected digest as "cannot verify" and accepts the file
  (`rom_identity.c:221`). Every ROM a player picks passes the "gate".
- **No netplay.** `smw_ios_game_netplay_ready()` requires
  `smw_ios_start()` to have bound the rollback replay callback, which needs a
  booted machine. It returns 0 on this build. `src/ios/smw_ios_game.c` has the
  rollback binding and the admission path; nothing on this branch exposes a
  lobby/transport to drive it.
- **One boot per process.** The descriptor sets `boot_attempted` and refuses a
  second `SnesInit` (the engine has no teardown), and the view controller
  documents it: after a failed boot the player must restart the app.