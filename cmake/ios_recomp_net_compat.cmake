# iOS-only compatibility for recomp-net's BSD route-table probe.
#
# iOS does not expose <net/route.h>. Route-table gateway discovery is an
# optional convenience used by the UPnP/NAT-PMP fallback; STUN and the
# authenticated relay/ICE transports remain available. Replace only that
# source translation unit in the build tree, leaving the pinned submodule
# checkout untouched.
function(smw_patch_recomp_net_for_ios_sdk)
    if(NOT TARGET recomp_net)
        message(FATAL_ERROR
            "SMW iOS net compatibility: recomp_net target was not created")
    endif()

    set(_rnet_source
        "\${SNESRECOMP_ROOT}/lib/recomp-net/src/nat/rnet_host_relay.c")
    if(NOT EXISTS "\${_rnet_source}")
        message(FATAL_ERROR
            "SMW iOS net compatibility: missing \${_rnet_source}")
    endif()

    file(READ "\${_rnet_source}" _rnet_text)

    set(_old_headers [=[
#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__) || defined(__OpenBSD__)
#include <net/if.h>
#include <net/route.h>
#include <sys/sysctl.h>
#endif
]=])
    set(_new_headers [=[
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#if (defined(__APPLE__) && !TARGET_OS_IPHONE) || defined(__FreeBSD__) || defined(__NetBSD__) || defined(__OpenBSD__)
#include <net/if.h>
#include <net/route.h>
#include <sys/sysctl.h>
#endif
]=])
    string(FIND "\${_rnet_text}" "\${_old_headers}" _header_at)
    if(_header_at LESS 0)
        message(FATAL_ERROR
            "SMW iOS net compatibility: recomp-net route include block changed; "
            "review the upstream source before updating this patch")
    endif()
    string(REPLACE "\${_old_headers}" "\${_new_headers}"
        _rnet_text "\${_rnet_text}")

    set(_old_gateway_branch
        "#elif defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__) || defined(__OpenBSD__)")
    set(_new_gateway_branch
        "#elif (defined(__APPLE__) && !TARGET_OS_IPHONE) || defined(__FreeBSD__) || defined(__NetBSD__) || defined(__OpenBSD__)")
    string(FIND "\${_rnet_text}" "\${_old_gateway_branch}" _branch_at)
    if(_branch_at LESS 0)
        message(FATAL_ERROR
            "SMW iOS net compatibility: recomp-net gateway branch changed; "
            "review the upstream source before updating this patch")
    endif()
    string(REPLACE "\${_old_gateway_branch}" "\${_new_gateway_branch}"
        _rnet_text "\${_rnet_text}")

    set(_patch_dir "\${CMAKE_CURRENT_BINARY_DIR}/ios-compat/recomp-net")
    file(MAKE_DIRECTORY "\${_patch_dir}")
    set(_patched_source "\${_patch_dir}/rnet_host_relay.c")
    file(WRITE "\${_patched_source}" "\${_rnet_text}")

    get_target_property(_rnet_sources recomp_net SOURCES)
    if(NOT _rnet_sources)
        message(FATAL_ERROR
            "SMW iOS net compatibility: recomp_net has no source list")
    endif()
    list(FILTER _rnet_sources EXCLUDE REGEX "(^|/)rnet_host_relay\\.c$")
    set_property(TARGET recomp_net PROPERTY SOURCES "\${_rnet_sources}")
    target_sources(recomp_net PRIVATE "\${_patched_source}")
    message(STATUS
        "SMW iOS: using SDK-compatible recomp-net gateway probe "
        "(iOS gateway discovery disabled; STUN/relay retained)")
endfunction()
