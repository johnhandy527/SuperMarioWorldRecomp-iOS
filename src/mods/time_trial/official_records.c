#include "official_records.h"
#include "common_rtl.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(sizeof(SmwOfficialRecordPackageHeader) == 120,
    "SOF1 v1 header layout must remain 120 bytes for signed canonicalization");
_Static_assert(sizeof(SmwOfficialRecordSample) == 20,
    "SOF1 v1 sample layout must remain 20 bytes for signed canonicalization");

#define SMW_OFFICIAL_RECORD_MAGIC 0x31464f53u /* SOF1 */
#define SMW_OFFICIAL_RECORD_VERSION 1u

static SmwOfficialRecordVerifyFn s_verifier;
static void *s_verifier_context;
static SmwOfficialRecordSample *s_samples;
static size_t s_sample_count;
static uint8_t s_level, s_players;
static uint32_t s_elapsed_frames;
static bool s_loaded;
static char s_loaded_root[512];

static uint32_t checksum_samples(const SmwOfficialRecordSample *samples,
                                 size_t count) {
  const uint8_t *bytes = (const uint8_t *)samples;
  size_t length = count * sizeof(*samples);
  uint32_t hash = 2166136261u;
  for (size_t i = 0; i < length; ++i) {
    hash ^= bytes[i];
    hash *= 16777619u;
  }
  return hash;
}

static bool official_path(char *out, size_t capacity, uint8_t level,
                          uint8_t players, const char *suffix) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return false;
  int n = snprintf(out, capacity,
      "%s/time-trial-official-v1-%02x-%u.sof%s", root, level, players,
      suffix ? suffix : "");
  return n > 0 && (size_t)n < capacity;
}

static bool read_package(FILE *file, SmwOfficialRecordPackageHeader *header,
                         SmwOfficialRecordSample **samples_out) {
  if (fread(header, sizeof(*header), 1, file) != 1) return false;
  if (header->magic != SMW_OFFICIAL_RECORD_MAGIC ||
      header->version != SMW_OFFICIAL_RECORD_VERSION ||
      header->reserved != 0 ||
      (header->players != 1 && header->players != 2) ||
      header->elapsed_frames == 0 ||
      header->sample_count == 0 ||
      header->sample_count > SMW_OFFICIAL_RECORD_MAX_FRAMES ||
      header->sample_count != header->elapsed_frames) return false;

  size_t count = (size_t)header->sample_count;
  SmwOfficialRecordSample *samples =
      (SmwOfficialRecordSample *)malloc(count * sizeof(*samples));
  if (!samples) return false;
  bool ok = fread(samples, sizeof(*samples), count, file) == count &&
      fgetc(file) == EOF &&
      checksum_samples(samples, count) == header->payload_checksum;
  if (!ok) { free(samples); return false; }
  *samples_out = samples;
  return true;
}

static bool persist_package(uint8_t level, uint8_t players,
    const SmwOfficialRecordPackageHeader *header,
    const SmwOfficialRecordSample *samples) {
  char path[1024], temporary[1032];
  if (!official_path(path, sizeof(path), level, players, "")) return false;
  if (snprintf(temporary, sizeof(temporary), "%s.tmp", path) >=
      (int)sizeof(temporary)) return false;
  RtlEnsureSaveDir();
  FILE *file = fopen(temporary, "wb");
  if (!file) return false;
  bool ok = fwrite(header, sizeof(*header), 1, file) == 1 &&
      fwrite(samples, sizeof(*samples), header->sample_count, file) ==
          header->sample_count;
  if (fflush(file) != 0) ok = false;
  if (fclose(file) != 0) ok = false;
  if (!ok || rename(temporary, path) != 0) {
    remove(temporary);
    return false;
  }
  return true;
}

static bool load_saved(uint8_t level, uint8_t players) {
  const char *root = RtlSaveRoot();
  if (!root || !*root || !s_verifier) return false;
  if (s_loaded && s_level == level && s_players == players &&
      strcmp(s_loaded_root, root) == 0) return s_sample_count != 0;
  free(s_samples);
  s_samples = NULL;
  s_sample_count = 0;
  s_loaded = false;
  if (snprintf(s_loaded_root, sizeof(s_loaded_root), "%s", root) >=
      (int)sizeof(s_loaded_root)) return false;
  char path[1024];
  if (!official_path(path, sizeof(path), level, players, "")) return false;
  FILE *file = fopen(path, "rb");
  if (!file) return false;
  SmwOfficialRecordPackageHeader header;
  SmwOfficialRecordSample *samples = NULL;
  bool ok = read_package(file, &header, &samples);
  fclose(file);
  if (ok) {
    SmwOfficialRecordPackageHeader canonical = header;
    memset(canonical.signature, 0, sizeof(canonical.signature));
    ok = header.level == level && header.players == players &&
        s_verifier(header.key_id, &canonical, header.signature,
            samples, header.sample_count, s_verifier_context);
  }
  if (!ok) { free(samples); return false; }
  s_samples = samples;
  s_sample_count = header.sample_count;
  s_level = level;
  s_players = players;
  s_elapsed_frames = header.elapsed_frames;
  s_loaded = true;
  return true;
}

void SmwOfficialRecordSetVerifier(SmwOfficialRecordVerifyFn verifier,
    void *context) {
  s_verifier = verifier;
  s_verifier_context = context;
  free(s_samples);
  s_samples = NULL;
  s_sample_count = 0;
  s_loaded = false;
  s_loaded_root[0] = '\0';
}

bool SmwOfficialRecordImportFile(const char *package_path) {
  if (!package_path || !*package_path || !s_verifier) return false;
  FILE *file = fopen(package_path, "rb");
  if (!file) return false;
  SmwOfficialRecordPackageHeader header;
  SmwOfficialRecordSample *samples = NULL;
  bool ok = read_package(file, &header, &samples);
  fclose(file);
  if (!ok) return false;

  SmwOfficialRecordPackageHeader canonical = header;
  memset(canonical.signature, 0, sizeof(canonical.signature));
  ok = s_verifier(header.key_id, &canonical, header.signature,
      samples, header.sample_count, s_verifier_context);
  if (ok) ok = persist_package(header.level, header.players, &header, samples);
  if (ok) {
    free(s_samples);
    s_samples = samples;
    s_sample_count = header.sample_count;
    s_level = header.level;
    s_players = header.players;
    s_elapsed_frames = header.elapsed_frames;
    s_loaded = true;
    const char *root = RtlSaveRoot();
    if (root) (void)snprintf(s_loaded_root, sizeof(s_loaded_root), "%s", root);
    samples = NULL;
  }
  free(samples);
  return ok;
}

bool SmwOfficialRecordAvailable(uint8_t level, unsigned players) {
  return load_saved(level, players == 2 ? 2 : 1);
}

bool SmwOfficialRecordPosition(uint8_t level, unsigned players,
    uint32_t elapsed_frame, int32_t *x1, int32_t *y1,
    int32_t *x2, int32_t *y2) {
  if (!load_saved(level, players == 2 ? 2 : 1) || !s_sample_count) return false;
  size_t index = elapsed_frame ? (size_t)(elapsed_frame - 1u) : 0u;
  if (index >= s_sample_count) index = s_sample_count - 1u;
  const SmwOfficialRecordSample *sample = &s_samples[index];
  if (x1) *x1 = sample->x1;
  if (y1) *y1 = sample->y1;
  if (x2) *x2 = sample->x2;
  if (y2) *y2 = sample->y2;
  return true;
}

uint32_t SmwOfficialRecordElapsedFrames(uint8_t level, unsigned players) {
  return load_saved(level, players == 2 ? 2 : 1) ? s_elapsed_frames : 0;
}
