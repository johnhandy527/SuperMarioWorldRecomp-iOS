#include "mods/time_trial/official_records.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *root = "/tmp/smw-official-record-test";
const char *RtlSaveRoot(void) { return root; }
void RtlEnsureSaveDir(void) { (void)mkdir(root, 0755); }

static bool reject_all(const uint8_t key_id[32],
    const SmwOfficialRecordPackageHeader *header,
    const uint8_t signature[64], const SmwOfficialRecordSample *samples,
    size_t count, void *context) {
  (void)key_id; (void)header; (void)signature; (void)samples; (void)count; (void)context;
  return false;
}

int main(void) {
  char path[256];
  (void)mkdir(root, 0755);
  (void)snprintf(path, sizeof(path), "%s/unsigned.sof", root);
  FILE *f = fopen(path, "wb");
  assert(f);
  SmwOfficialRecordPackageHeader h = {0};
  h.magic = 0x31464f53u; h.version = 1; h.level = 0x29; h.players = 1;
  h.elapsed_frames = 1; h.sample_count = 1;
  SmwOfficialRecordSample sample = {1, 0, 10, 20, 0, 0};
  /* FNV checksum of the one sample; authentication remains separate. */
  const unsigned char *bytes = (const unsigned char *)&sample;
  uint32_t hash = 2166136261u;
  for (size_t i = 0; i < sizeof(sample); ++i) { hash ^= bytes[i]; hash *= 16777619u; }
  h.payload_checksum = hash;
  assert(fwrite(&h, sizeof(h), 1, f) == 1);
  assert(fwrite(&sample, sizeof(sample), 1, f) == 1);
  assert(fclose(f) == 0);

  assert(!SmwOfficialRecordImportFile(path)); /* no trust root */
  SmwOfficialRecordSetVerifier(reject_all, NULL);
  assert(!SmwOfficialRecordImportFile(path)); /* invalid signature */
  assert(!SmwOfficialRecordAvailable(0x29, 1));
  puts("Official record importer rejects unsigned and untrusted packages.");
  return 0;
}
