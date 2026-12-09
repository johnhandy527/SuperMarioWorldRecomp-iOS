#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Apple CryptoKit Ed25519 verifier. Publisher keys are loaded only from the
 * app-signed Info.plist trust store; an absent/unknown key always fails. */
bool SmwOfficialRecordAppleVerify(
    const uint8_t key_id[32],
    const void *canonical_header,
    const uint8_t signature[64],
    const void *samples,
    size_t sample_count,
    void *context);

#ifdef __cplusplus
}
#endif
