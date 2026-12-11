/* Test-only sha256_compute() provider for the ROM-free harness.
 *
 * snesrecomp/runner/src/sha256.c delegates to rmod_sha256_bytes(), which
 * lives only in recomp-mod-core's C++ runtime.cpp. Linking that runtime
 * into this small C harness would drag in the whole mod runtime, so the
 * harness instead backs the same sha256_compute() contract (runner
 * sha256.h) directly with the dependency-free C primitive
 * rmod_sha256_compute() from rmod_sha256.c -- the exact function
 * rmod_sha256_bytes() itself calls. Argument guarding mirrors
 * rmod_sha256_bytes(): no output buffer, or NULL input with nonzero
 * length, is a no-op rather than a crash. */
#include "sha256.h"

#include <recomp_mod/sha256.h>

void sha256_compute(const uint8_t *data, size_t len, uint8_t out[32]) {
    if (!out || (!data && len)) return;
    rmod_sha256_compute(data, len, out);
}
