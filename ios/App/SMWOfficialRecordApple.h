#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "mods/time_trial/official_records.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Apple CryptoKit Ed25519 verifier. Publisher keys are loaded only from the
 * app-signed Info.plist trust store; an absent/unknown key always fails. */
bool SmwOfficialRecordAppleVerify(
    const uint8_t key_id[SMW_OFFICIAL_RECORD_KEY_ID_BYTES],
    const SmwOfficialRecordPackageHeader *canonical_header,
    const uint8_t signature[SMW_OFFICIAL_RECORD_SIGNATURE_BYTES],
    const SmwOfficialRecordSample *samples,
    size_t sample_count,
    void *context);

#ifdef __cplusplus
}
#endif
