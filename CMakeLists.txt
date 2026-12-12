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
    # Online Host/Join uses recomp-net ICE signaling and NAT traversal. Keep
    # this scoped to iOS so the established desktop build configuration is
    # unchanged.
    set(SNESRECOMP_NET_ICE ON CACHE BOOL "Enable ICE for iPadOS online multiplayer" FORCE)
    # The iOS archive is a static game/runtime library consumed by the native
    # UIKit app target. Never compile the desktop process entry point into it.
    set(SMW_IOS_TITLE_SOURCES ${SMW_TITLE_SOURCES})
    list(APPEND SMW_IOS_TITLE_SOURCES src/ios/smw_ios_lobby_bridge.c)
    list(REMOVE_ITEM SMW_IOS_TITLE_SOURCES
        src/main.c
        # These plugins are coupled to the desktop launcher / SDL dialog UI.
        # The UIKit host has its own native presentation and lifecycle.
        src/mods/smw_widescreen_plugin.c
        src/mods/smw_falcon_plugin.c)
    # Replace the desktop SDL worker with the native pthread-backed
    # storage worker; it preserves copied-image ordering without SDL.
    list(REMOVE_ITEM SMW_IOS_TITLE_SOURCES src/mods/coop/coop_storage.c)
    list(APPEND SMW_IOS_TITLE_SOURCES src/mods/coop/coop_storage_ios.c)
    if(SNESRECOMP_SETUP_HOST)
        # A setup-host validation build has no ROM-derived funcs.h/variables.h
        # or dispatch table. Omit the generated-code-dependent game loop and
        # use explicit non-playable stubs so the native SDK host can be linked.
        # ROM-backed builds retain both original SMW translation units.
        list(REMOVE_ITEM SMW_IOS_TITLE_SOURCES
            src/smw_00.c src/smw_rtl.c
            src/mods/falcon/smw_falcon_combat_apply.c
            src/mods/falcon/smw_falcon_presentation_runtime.c
            src/mods/smw_falcon_plugin.c)
        list(APPEND SMW_IOS_TITLE_SOURCES src/smw_setup_host_stubs.c)
    endif()
    if(NOT SNESRECOMP_SETUP_HOST)
        # The Falcon desktop plugin is intentionally excluded from iOS, but
        # the shared save-state path still calls its restore hook.
        list(APPEND SMW_IOS_TITLE_SOURCES src/smw_ios_plugin_stubs.c)
    endif()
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
    # Xcode cannot represent generator-expression source entries that differ
    # between Debug and Release. The shared diagnostics module adds the
    # debug-only server through such an entry; it is not part of the iOS host.
    get_target_property(_smw_ios_sources ${SMW_TARGET} SOURCES)
    list(FILTER _smw_ios_sources EXCLUDE REGEX "debug_server\\.c")
    set_property(TARGET ${SMW_TARGET} PROPERTY SOURCES "${_smw_ios_sources}")

    # recomp-net's BSD route-table gateway probe uses net/route.h, which is
    # absent from the iOS SDK. Keep the portable STUN/relay transports and
    # disable only this optional local-gateway discovery on iOS.
    include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/ios_recomp_net_compat.cmake")
    smw_patch_recomp_net_for_ios_sdk()
    if(CMAKE_GENERATOR STREQUAL "Xcode")
        # Xcode cannot encode config-dependent source COMPILE_DEFINITIONS.
        # The shared diagnostics module attaches Debug-only generator
        # expressions to runner translation units. Diagnostics are disabled
        # for this iOS app build; retain all non-config-dependent definitions
        # (for example the selected native APU implementation).
        get_target_property(_smw_xcode_sources ${SMW_TARGET} SOURCES)
        foreach(_smw_source IN LISTS _smw_xcode_sources)
            if(_smw_source MATCHES "^\\$<")
                continue()
            endif()
            get_source_file_property(_smw_source_definitions
                "${_smw_source}" COMPILE_DEFINITIONS)
            if(_smw_source_definitions AND
               NOT _smw_source_definitions STREQUAL "NOTFOUND")
                list(FILTER _smw_source_definitions EXCLUDE REGEX "CONFIG:Debug")
                set_source_files_properties("${_smw_source}"
                    PROPERTIES COMPILE_DEFINITIONS "${_smw_source_definitions}")
            endif()
        endforeach()
    endif()

    # The framework requires every target that ships the preloaded mod catalog
    # to declare it explicitly. This applies to the native iOS game library too.
    snesrecomp_target_mod_catalog(${SMW_TARGET}
        "${CMAKE_CURRENT_SOURCE_DIR}/mods/preloaded")
    # The SMW iOS descriptor includes the app-owned Metal presenter header.
    target_include_directories(${SMW_TARGET} PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/ios/Renderer")

    # Build the actual UIKit application bundle in the same Xcode project as
    # the native game archive. The desktop executable path below is unchanged.
    enable_language(OBJC)
    add_executable(SMWRecompIOS MACOSX_BUNDLE
        ios/App/main.m
        ios/App/SMWAppDelegate.m
        ios/App/SMWGameViewController.m
        ios/Networking/SMWDirectIPClient.m
        ios/Networking/SMWDirectIPHost.m
        ios/Renderer/SMWMetalRenderer.m)
    target_include_directories(SMWRecompIOS PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/ios"
        "${CMAKE_CURRENT_SOURCE_DIR}/ios/Renderer"
        "${CMAKE_CURRENT_SOURCE_DIR}/src"
        "${CMAKE_CURRENT_SOURCE_DIR}/src/ios"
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
    find_library(SMW_NETWORK Network REQUIRED)
    # CGRectZero et al. live in CoreGraphics; the iOS 26.5 SDK no longer
    # pulls it in transitively through UIKit for this target.
    find_library(SMW_COREGRAPHICS CoreGraphics REQUIRED)
    target_link_libraries(SMWRecompIOS PRIVATE
        ${SMW_TARGET}
        ${SMW_UIKIT}
        ${SMW_METAL}
        ${SMW_QUARTZCORE}
        ${SMW_UNIFORM_TYPE_IDENTIFIERS}
        ${SMW_AVFAUDIO}
        ${SMW_GAMECONTROLLER}
        ${SMW_NETWORK}
        ${SMW_COREGRAPHICS})
    set_target_properties(SMWRecompIOS PROPERTIES
        MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/ios/Info.plist"
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "com.example.smwrecomp.ios"
        XCODE_ATTRIBUTE_PRODUCT_NAME "Super Mario World Recomp"
        XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
        XCODE_ATTRIBUTE_SUPPORTS_MACCATALYST "NO"
        # Xcode 27 dropped iOS < 15.0 deployment targets (supported range
        # 15.0-27.1.x); 15.0 is the minimum that builds on both toolchains.
        XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "15.0"
        XCODE_ATTRIBUTE_GENERATE_INFOPLIST_FILE "NO")
else()
    # Preserve the established desktop executable, SDL host, launcher,
    # content staging, and build-identity behavior without modification.
    set(SMW_DESKTOP_TITLE_SOURCES ${SMW_TITLE_SOURCES})
    if(SNESRECOMP_SETUP_HOST)
        # No ROM-derived funcs.h/variables.h are available in CI setup-host
        # builds. Keep the real desktop entry/host and shared engine, but use
        # explicit title stubs instead of compiling guest-dependent units.
        list(REMOVE_ITEM SMW_DESKTOP_TITLE_SOURCES
            src/smw_00.c src/smw_rtl.c
            src/mods/falcon/smw_falcon_combat_apply.c
            src/mods/falcon/smw_falcon_presentation_runtime.c
            src/mods/smw_falcon_plugin.c)
        list(APPEND SMW_DESKTOP_TITLE_SOURCES src/smw_setup_host_stubs.c)
    endif()
    snesrecomp_add_game(${SMW_TARGET} TIER2 METADATA "${SMW_METADATA}"
        SOURCES ${SMW_DESKTOP_TITLE_SOURCES} ${SMW_OVERRIDE_SOURCES}
        DEFINITIONS ${SMW_DEFINITIONS}
        IDENTITY_SOURCES src/main.c src/smw_replay.c)
endif()
if(SMW_TARGET STREQUAL "SuperMarioWorldCoopSNESRecomp")
    snesrecomp_target_content_packs(${SMW_TARGET})
endif()
