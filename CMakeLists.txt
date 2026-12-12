cmake_minimum_required(VERSION 3.24)
project(SuperMarioWorldSNESRecomp LANGUAGES C CXX)
set(SNESRECOMP_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/snesrecomp" CACHE PATH "Shared engine checkout")
include("${SNESRECOMP_ROOT}/cmake/SnesGame.cmake")
file(GLOB SMW_OVERRIDE_SOURCES CONFIGURE_DEPENDS overrides/*/*.c)
set(SMW_TITLE_SOURCES
    src/main.c
    src/ios/smw_ios_game.c
    src/ios/smw_ios_lobby_bridge.c
    src/smw_replay.c
    src/smw_00.c
    src/gen_stubs.c
    src/smw_cpu_infra.c
    src/smw_rtl.c
    src/smw_video.c
    src/smw_renderer.c
    src/smw_renderer_hooks.c
    src/smw_spc_player.c
    src/mods/falcon/falcon_locomotion.c
    src/mods/falcon/captain_falcon_foreign.c
    src/mods/falcon/smw_falcon_combat_policy.c
    src/mods/falcon/smw_falcon_combat_apply.c
    src/mods/falcon/falcon_presentation.c
    src/mods/falcon/smw_falcon_audio.c
    src/mods/falcon/smw_falcon_presentation_runtime.c
    src/mods/smw_falcon_plugin.c
    src/mods/smw_widescreen_plugin.c
    src/mods/smw_msu1_plugin.c
    src/mods/smw_coop_plugin.c
    src/mods/coop/coop_session.c
    src/mods/coop/coop_state.c
    src/mods/coop/coop_guest.c
    src/mods/coop/coop_machine.c
    src/mods/coop/coop_runtime.c
    src/mods/coop/coop_storage.c
    src/mods/coop/coop_simulation.c
    src/mods/coop/coop_terrain.c
    src/mods/coop/coop_presentation.c
)
if(SNESRECOMP_ENABLE_LUA)
    list(APPEND SMW_TITLE_SOURCES src/lua_fire_stream.c)
endif()
set(SMW_TARGET SuperMarioWorldSNESRecomp)
set(SMW_METADATA "${CMAKE_CURRENT_SOURCE_DIR}/title.json")
set(SMW_DEFINITIONS SMW_DISABLE_LM=1 SMW_RASTER_TRACK_WRITES=1)
if(SNESRECOMP_SELECTED_EXECUTABLE STREQUAL "SuperMarioWorldCoopSNESRecomp")
    if(SNESRECOMP_ENABLE_LUA)
        message(FATAL_ERROR "Lua fire stream and the IPS co-op cartridge cannot be combined")
    endif()
    set(SMW_TARGET SuperMarioWorldCoopSNESRecomp)
    set(SMW_METADATA "${CMAKE_CURRENT_SOURCE_DIR}/title-coop.json")
    list(APPEND SMW_TITLE_SOURCES src/coop_patch.c)
    list(APPEND SMW_DEFINITIONS SMW_COOP_BUILD=1)
endif()
if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    # An iPadOS app must contain the actual ROM-generated guest translation
    # units. Never let the framework's setup-host dispatcher (which only
    # offers a generate-on-device wizard) become a falsely playable app.
    if(SNESRECOMP_SETUP_HOST)
        message(FATAL_ERROR
            "The iPadOS app cannot be built with SNESRECOMP_SETUP_HOST=ON. "
            "Generate the real SMW game code from your verified ROM first.")
    endif()
    if(NOT SNESRECOMP_GENERATED_DIR)
        set(_SMW_IOS_GENERATED_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated")
    else()
        set(_SMW_IOS_GENERATED_DIR "${SNESRECOMP_GENERATED_DIR}")
    endif()
    if(NOT EXISTS "${_SMW_IOS_GENERATED_DIR}/dispatch_v2.c")
        message(FATAL_ERROR
            "The iPadOS app requires ROM-generated code at "
            "${_SMW_IOS_GENERATED_DIR}/dispatch_v2.c. "
            "Run ios/build_xcode.sh with ROM_PATH set to your verified ROM.")
    endif()
    if(NOT SMW_TARGET STREQUAL "SuperMarioWorldCoopSNESRecomp")
        message(FATAL_ERROR "The native iPad app target requires SuperMarioWorldCoopSNESRecomp")
    endif()
    enable_language(OBJC)
    # Online hosted rooms use recomp-net ICE signaling; compile the same
    # transport used by the shared waiting-room backend into the iOS game.
    set(SNESRECOMP_NET_ICE ON CACHE BOOL "" FORCE)
    snesrecomp_add_ios_game(${SMW_TARGET} METADATA "${SMW_METADATA}"
        SOURCES ${SMW_TITLE_SOURCES} ${SMW_OVERRIDE_SOURCES}
        DEFINITIONS ${SMW_DEFINITIONS})

    set(SMW_IOS_APP_TARGET "SuperMarioWorldCoopIPad")
    set(SMW_IOS_MINIMUM_DEPLOYMENT_TARGET "14.0")
    set(SMW_IOS_BUNDLE_IDENTIFIER "com.example.smwrecomp.ios" CACHE STRING "Bundle identifier for the iPadOS app")
    add_executable(${SMW_IOS_APP_TARGET} MACOSX_BUNDLE
        ios/App/main.m
        ios/App/SMWAppDelegate.m
        ios/App/SMWGameViewController.m
        ios/App/SMWAudioOutput.m
        ios/Renderer/SMWMetalRenderer.m)
    target_include_directories(${SMW_IOS_APP_TARGET} PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/src/ios"
        "${CMAKE_CURRENT_SOURCE_DIR}/ios/Renderer"
        "${SNESRECOMP_ROOT}/runner/src"
        "${SNESRECOMP_ROOT}/runner/src/ios")
    target_link_libraries(${SMW_IOS_APP_TARGET} PRIVATE
        ${SMW_TARGET}
        "-framework UIKit"
        "-framework Foundation"
        "-framework UniformTypeIdentifiers"
        "-framework GameController"
        "-framework QuartzCore"
        "-framework Metal"
        "-framework CoreGraphics"
        "-framework AVFoundation"
        "-framework AudioToolbox")
    set_target_properties(${SMW_IOS_APP_TARGET} PROPERTIES
        MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/ios/App/Info.plist"
        MACOSX_BUNDLE_GUI_IDENTIFIER "${SMW_IOS_BUNDLE_IDENTIFIER}"
        MACOSX_BUNDLE_BUNDLE_NAME "Super Mario World Co-op"
        MACOSX_BUNDLE_SHORT_VERSION_STRING "0.1.0"
        MACOSX_BUNDLE_BUNDLE_VERSION "1"
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${SMW_IOS_BUNDLE_IDENTIFIER}"
        XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
        XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "${SMW_IOS_MINIMUM_DEPLOYMENT_TARGET}"
        XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS "iphoneos iphonesimulator"
        XCODE_ATTRIBUTE_CODE_SIGN_STYLE "Automatic"
        XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "Apple Development"
        XCODE_ATTRIBUTE_CLANG_ENABLE_OBJC_ARC "YES"
        XCODE_ATTRIBUTE_GENERATE_INFOPLIST_FILE "NO")
    add_custom_command(TARGET ${SMW_IOS_APP_TARGET} POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory
            "$<TARGET_BUNDLE_CONTENT_DIR:${SMW_IOS_APP_TARGET}>/assets/patches"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${CMAKE_CURRENT_SOURCE_DIR}/recomp/coop/smw_coop.ips"
            "$<TARGET_BUNDLE_CONTENT_DIR:${SMW_IOS_APP_TARGET}>/assets/patches/smw_coop.ips"
        COMMENT "Packaging verified SMW co-op IPS into the iOS app bundle"
        VERBATIM)
else()
    snesrecomp_add_game(${SMW_TARGET} TIER2 METADATA "${SMW_METADATA}"
        SOURCES ${SMW_TITLE_SOURCES} ${SMW_OVERRIDE_SOURCES}
        DEFINITIONS ${SMW_DEFINITIONS}
        IDENTITY_SOURCES src/main.c src/smw_replay.c)
    if(SMW_TARGET STREQUAL "SuperMarioWorldCoopSNESRecomp")
        snesrecomp_target_content_packs(${SMW_TARGET})
    endif()
endif()
