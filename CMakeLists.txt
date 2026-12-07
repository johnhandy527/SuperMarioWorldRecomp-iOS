cmake_minimum_required(VERSION 3.24)
project(SuperMarioWorldSNESRecomp LANGUAGES C CXX)
set(SNESRECOMP_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/snesrecomp" CACHE PATH "Shared engine checkout")
include("${SNESRECOMP_ROOT}/cmake/SnesGame.cmake")
file(GLOB SMW_OVERRIDE_SOURCES CONFIGURE_DEPENDS overrides/*/*.c)
set(SMW_TITLE_SOURCES
    src/main.c
    src/smw_game_runtime.c
    src/ios/smw_ios_game.c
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
    # The iOS archive is a static game/runtime library consumed by the native
    # UIKit app target. Never compile the desktop process entry point into it.
    set(SMW_IOS_TITLE_SOURCES ${SMW_TITLE_SOURCES})
    list(REMOVE_ITEM SMW_IOS_TITLE_SOURCES src/main.c)
    file(READ "${SMW_METADATA}" _smw_metadata_json)
    string(JSON SMW_IOS_CFG_DIR ERROR_VARIABLE _smw_no_cfg_dir
        GET "${_smw_metadata_json}" cfg_dir)
    if(_smw_no_cfg_dir)
        set(SMW_IOS_CFG_DIR "${CMAKE_CURRENT_SOURCE_DIR}/recomp")
    else()
        set(SMW_IOS_CFG_DIR "${CMAKE_CURRENT_SOURCE_DIR}/${SMW_IOS_CFG_DIR}")
    endif()
    snesrecomp_add_ios_game(${SMW_TARGET}
        METADATA "${SMW_METADATA}"
        CFG_DIR "${SMW_IOS_CFG_DIR}"
        SOURCES ${SMW_IOS_TITLE_SOURCES} ${SMW_OVERRIDE_SOURCES}
        DEFINITIONS ${SMW_DEFINITIONS})
    # The framework requires every target that ships the preloaded mod catalog
    # to declare it explicitly. This applies to the native iOS game library too.
    snesrecomp_target_mod_catalog(${SMW_TARGET}
        "${CMAKE_CURRENT_SOURCE_DIR}/mods/preloaded")
    # The SMW iOS descriptor includes the app-owned Metal presenter header.
    target_include_directories(${SMW_TARGET} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

    # Build the actual UIKit application bundle in the same Xcode project as
    # the native game archive. The desktop executable path below is unchanged.
    enable_language(OBJC)
    add_executable(SMWRecompIOS MACOSX_BUNDLE
        ios/App/main.m
        ios/App/SMWAppDelegate.m
        ios/App/SMWGameViewController.m
        ios/Renderer/SMWMetalRenderer.m)
    target_include_directories(SMWRecompIOS PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}"
        "${CMAKE_CURRENT_SOURCE_DIR}/src"
        "${SNESRECOMP_ROOT}/runner/src"
        "${SNESRECOMP_ROOT}/runner/src/ios")
    target_compile_options(SMWRecompIOS PRIVATE
        $<$<COMPILE_LANGUAGE:OBJC>:-fobjc-arc>)
    find_library(SMW_UIKIT UIKit REQUIRED)
    find_library(SMW_METAL Metal REQUIRED)
    find_library(SMW_QUARTZCORE QuartzCore REQUIRED)
    find_library(SMW_UNIFORM_TYPE_IDENTIFIERS UniformTypeIdentifiers REQUIRED)
    find_library(SMW_AVFAUDIO AVFAudio REQUIRED)
    find_library(SMW_GAMECONTROLLER GameController REQUIRED)
    target_link_libraries(SMWRecompIOS PRIVATE
        ${SMW_TARGET}
        ${SMW_UIKIT}
        ${SMW_METAL}
        ${SMW_QUARTZCORE}
        ${SMW_UNIFORM_TYPE_IDENTIFIERS}
        ${SMW_AVFAUDIO}
        ${SMW_GAMECONTROLLER})
    set_target_properties(SMWRecompIOS PROPERTIES
        MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/ios/Info.plist"
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "com.example.smwrecomp.ios"
        XCODE_ATTRIBUTE_PRODUCT_NAME "Super Mario World Recomp"
        XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
        XCODE_ATTRIBUTE_SUPPORTS_MACCATALYST "NO"
        XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "14.0"
        XCODE_ATTRIBUTE_GENERATE_INFOPLIST_FILE "NO")
else()
    # Preserve the established desktop executable, SDL host, launcher,
    # content staging, and build-identity behavior without modification.
    snesrecomp_add_game(${SMW_TARGET} TIER2 METADATA "${SMW_METADATA}"
        SOURCES ${SMW_TITLE_SOURCES} ${SMW_OVERRIDE_SOURCES}
        DEFINITIONS ${SMW_DEFINITIONS}
        IDENTITY_SOURCES src/main.c src/smw_replay.c)
endif()
if(SMW_TARGET STREQUAL "SuperMarioWorldCoopSNESRecomp")
    snesrecomp_target_content_packs(${SMW_TARGET})
endif()
