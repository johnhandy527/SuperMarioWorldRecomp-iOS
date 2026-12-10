#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SMW_OFFICIAL_RECORD_KEY_ID_BYTES 32u
#define SMW_OFFICIAL_RECORD_SIGNATURE_BYTES 64u
#define SMW_OFFICIAL_RECORD_MAX_FRAMES (60u * 60u * 30u)

typedef struct SmwOfficialRecordSample {
  uint16_t player1, player2;
  int32_t x1, y1, x2, y2;
} SmwOfficialRecordSample;

/* Wire format v1. Integers are little-endian; signature covers every header
 * field except signature[] plus the complete sample array. */
typedef struct SmwOfficialRecordPackageHeader {
  uint32_t magic;
  uint32_t version;
  uint8_t level;
  uint8_t players;
  uint16_t reserved;
  uint32_t elapsed_frames;
  uint32_t sample_count;
  uint8_t key_id[SMW_OFFICIAL_RECORD_KEY_ID_BYTES];
  uint8_t signature[SMW_OFFICIAL_RECORD_SIGNATURE_BYTES];
  uint32_t payload_checksum;
} SmwOfficialRecordPackageHeader;

/* The platform supplies a real Ed25519/trust-store verifier. It must reject
 * unknown key IDs and verify the canonical header (signature bytes zeroed)
 * plus payload. No verifier means fail-closed; hashes are not signatures. */
typedef bool (*SmwOfficialRecordVerifyFn)(
    const uint8_t key_id[SMW_OFFICIAL_RECORD_KEY_ID_BYTES],
    const SmwOfficialRecordPackageHeader *header,
    const uint8_t signature[SMW_OFFICIAL_RECORD_SIGNATURE_BYTES],
    const SmwOfficialRecordSample *samples,
    size_t sample_count,
    void *context);

void SmwOfficialRecordSetVerifier(SmwOfficialRecordVerifyFn verifier,
    void *context);
bool SmwOfficialRecordImportFile(const char *package_path);
bool SmwOfficialRecordAvailable(uint8_t level, unsigned players);
bool SmwOfficialRecordPosition(uint8_t level, unsigned players,
    uint32_t elapsed_frame, int32_t *x1, int32_t *y1,
    int32_t *x2, int32_t *y2);
uint32_t SmwOfficialRecordElapsedFrames(uint8_t level, unsigned players);

#ifdef __cplusplus
}
#endif
