#!/usr/bin/env python3
"""Source contract for the native UIKit/Xcode iPad app target."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def before(source: str, first: str, second: str) -> None:
    assert source.index(first) < source.index(second), f"{first!r} must precede {second!r}"


def main() -> None:
    cmake = read("CMakeLists.txt")
    app = read("ios/App/SMWGameViewController.m")
    audio = read("ios/App/SMWAudioOutput.m")
    metal = read("ios/Renderer/SMWMetalRenderer.m")
    lobby = read("src/ios/smw_ios_lobby_bridge.c")
    lobby_header = read("src/ios/smw_ios_lobby_bridge.h")
    delegate = read("ios/App/SMWAppDelegate.m")
    descriptor = read("src/ios/smw_ios_game.c")
    build = read("ios/build_xcode.sh")
    info = read("ios/App/Info.plist")
    ios_readme = read("ios/README.md")
    physical_validation = read("ios/PHYSICAL_VALIDATION.md")
    online_coop = read("ios/ONLINE_COOP.md")
    framework_cmake = read("snesrecomp/cmake/SnesGame.cmake")
    framework_host = read("snesrecomp/runner/runner.cmake")

    assert 'if(CMAKE_SYSTEM_NAME STREQUAL "iOS")' in cmake
    assert "snesrecomp_add_ios_game(${SMW_TARGET}" in cmake
    assert 'add_executable(${SMW_IOS_APP_TARGET} MACOSX_BUNDLE' in cmake
    assert "SuperMarioWorldCoopIPad" in cmake
    assert "ios/App/SMWAudioOutput.m" in cmake
    assert "src/ios/smw_ios_lobby_bridge.c" in cmake
    assert "SNESRECOMP_NET_ICE ON CACHE BOOL" in cmake
    assert '"-framework AVFoundation"' in cmake
    assert '"-framework AudioToolbox"' in cmake
    assert 'XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "${SMW_IOS_MINIMUM_DEPLOYMENT_TARGET}"' in cmake
    assert 'set(SMW_IOS_MINIMUM_DEPLOYMENT_TARGET "14.0")' in cmake
    assert "SMW_COOP_BUILD=1" in cmake
    assert "snesrecomp_add_game(${SMW_TARGET} TIER2" in cmake
    assert "TARGET_BUNDLE_CONTENT_DIR" in cmake
    assert "assets/patches/smw_coop.ips" in cmake
    assert "snesrecomp_add_ios_game" in framework_cmake
    assert "snesrecomp_target_content_packs(${target})" in framework_cmake
    assert "snesrecomp_target_ios_native_host(${target})" in framework_cmake
    assert "function(snesrecomp_target_ios_native_host target)" in framework_host

    assert "UIApplicationMain" in read("ios/App/main.m")
    assert "SMWGameViewController" in delegate
    assert "UIDocumentPickerViewController" in app
    assert 'isEqualToString:@"sfc"' in app and 'isEqualToString:@"smc"' in app
    assert "smw_ios_game_configure" in app
    assert "snesrecomp_ios_host_start" in app
    assert "snesrecomp_ios_host_iterate" in app
    assert "snesrecomp_ios_host_set_touch" in app
    assert "UIApplicationWillResignActiveNotification" in app
    assert "UIApplicationDidBecomeActiveNotification" in app
    assert "UIApplicationWillTerminateNotification" in app
    assert "smw_ios_game_flush_sram" in app and "smw_ios_game_flush_sram" in descriptor
    assert "SmwCoopQueueStorage()" in descriptor and "SmwCoopFinishStorage()" in descriptor
    assert "self.displayLink.paused = YES" in app
    assert "self.displayLink.paused = NO" in app
    assert "smw_ios_game_set_frame_callback" in app
    assert "SMWMetalRenderer.m" in cmake
    assert '"-framework Metal"' in cmake
    assert "CAMetalLayer" in app and "smw_ios_metal_renderer_set_layer" in app
    assert "smw_ios_metal_renderer_present" in app and "smw_ios_metal_renderer_present" in metal
    assert "MTLCreateSystemDefaultDevice" in metal
    assert "MTLPixelFormatBGRA8Unorm" in metal
    # SNES pixels are packed 0x00RRGGBB; the CAMetalLayer must force alpha opaque.
    assert "float4(color.rgb,1.0)" in metal
    assert "gameImageView.image" not in app
    assert "#import <GameController/GameController.h>" in app
    assert "GCControllerDidConnectNotification" in app
    assert "GCControllerDidDisconnectNotification" in app
    assert "assignControllerPlayerIndexes" in app
    assert "(GCControllerPlayerIndex)i" in app
    assert "pollControllerInputs" in app
    assert "snesrecomp_ios_host_set_controller" in app
    assert "buttonsForController" in app
    assert "#import \"SMWAudioOutput.h\"" in app
    assert "[self.audioOutput start:&audioError]" in app
    assert "[self.audioOutput stop]" in app
    assert "AudioUnitSetProperty" in audio
    assert "kAudioUnitSubType_RemoteIO" in audio
    assert "RtlRenderAudio((int16_t *)buffer->mData" in audio
    assert "RtlSetAudioOutputRate" in audio
    assert "AVAudioSessionInterruptionNotification" in audio
    assert "AVAudioSessionInterruptionOptionShouldResume" in audio
    assert "smw_ios_lobby_connect" in lobby_header
    assert "smw_ios_lobby_host" in lobby_header
    assert "smw_ios_lobby_join" in lobby_header
    assert "smw_ios_lobby_set_ready" in lobby_header
    assert "smw_ios_lobby_start" in lobby_header
    assert "snes_lobby_create" in lobby
    assert "snes_lobby_join(" in lobby
    assert "snes_lobby_member_get" in lobby
    assert "snes_lobby_set_ready" in lobby
    assert "snes_lobby_request_start" in lobby
    assert "snes_lobby_try_fill_launch" in lobby
    assert "snes_netplay_start(&cfg)" in lobby
    assert "launch.player_count != 2" in lobby
    assert "cfg.slot_count = 2" in lobby
    assert "snes_netplay_peer_disconnected(10000)" in lobby
    assert "snes_netplay_return_to_lobby_requested()" in lobby
    assert "snes_netplay_clear_return_to_lobby()" in lobby
    assert "room is retained" in lobby
    assert "smw_ios_lobby_pump" in app
    assert "Browse Rooms" in app
    assert "Host a Room" in app
    assert "Join by Room Code" in app
    assert "Ready" in app and "Start Match" in app
    assert "lobby.in_lobby && !lobby.session_started" in app
    assert "g_launch_attempted" in lobby
    assert "showOnlineMenu" in app
    assert "platform-neutral lobby/session bridge" in ios_readme
    assert "native netplay lobby/session UI are not yet implemented" not in ios_readme
    assert "Lobby and session integration" in physical_validation
    assert "second device" not in physical_validation.lower()
    assert "two physical devices" not in online_coop.lower()
    # Objective-C method bodies must live in the implementation, not the class extension.
    extension = app.split("@end", 1)[0]
    assert "{\n" not in extension[extension.index("@interface SMWGameViewController"):]
    assert app.count("@implementation SMWGameViewController") == 1
    assert app.index("static void SMWUIKitFrameCallback") < app.index("@implementation SMWGameViewController")
    assert app.index("@implementation SMWGameViewController") < app.index("- (void)showOnlineMenu {")
    assert "else if (!snapshot.service_ready)" in app
    assert "toggleLobbyReady" in app
    assert "startLobbyMatch" in app
    before(app, "if (lobby.in_lobby && !lobby.session_started) return;", "snesrecomp_ios_host_iterate")
    assert "PpuBeginDrawing" in descriptor
    assert ".present = smw_ios_present_frame" in descriptor
    assert "smw_falcon_presentation_present" in descriptor

    before(app, "smw_ios_game_set_frame_callback", "smw_ios_game_configure")
    before(app, "smw_ios_game_configure", "snesrecomp_ios_host_start")
    before(descriptor, "if (!smw_ios_prepare_persistent_save_root())", "snesrecomp_host_engine_boot(")
    assert "CFBundlePackageType" in info and "<string>APPL</string>" in info
    assert "pinned to the Xcode" not in build
    assert "ROM_PATH" in build and "--generate-only" in build
    assert "-DSNESRECOMP_SETUP_HOST=OFF" in build
    assert "SNESRECOMP_SETUP_HOST" in cmake
    assert "cannot be built with SNESRECOMP_SETUP_HOST=ON" in cmake
    assert "dispatch_v2.c" in cmake
    assert "SNESRECOMP_GENERATED_DIR" in build
    assert 'if [ "${EXPORT_IPA:-0}" = "1" ]' in build
    assert "xcodebuild -exportArchive" in build
    assert "ExportOptions.plist" in build
    assert "-G Xcode" in build and "xcodebuild" in build and "devicectl device install app" in build

    print("Native UIKit/Xcode app target source contract: OK")


if __name__ == "__main__":
    main()
