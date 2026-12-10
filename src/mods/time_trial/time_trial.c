#include "time_trial.h"

#include "common_rtl.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SMW_TIME_TRIAL_MAGIC 0x31545453u /* STT1 */
#define SMW_TIME_TRIAL_VERSION 1u
#define SMW_TIME_TRIAL_LEVELS 256u
#define SMW_TIME_TRIAL_PLAYER_TYPES 2u
#define SMW_TIME_TRIAL_FILE "time-trial-best-v1.dat"

typedef struct SmwTimeTrialFile {
  uint32_t magic;
  uint32_t version;
  uint32_t best[SMW_TIME_TRIAL_LEVELS][SMW_TIME_TRIAL_PLAYER_TYPES];
} SmwTimeTrialFile;

typedef struct SmwTimeTrialRun {
  bool started;
  bool finished;
  bool saw_level_exit;
  bool pending_commit;
  uint8_t level;
  uint8_t players;
  uint32_t start_frame;
  uint32_t finish_frame;
  uint32_t exit_frame;
  uint32_t last_frame;
} SmwTimeTrialRun;

#define SMW_TIME_TRIAL_REPLAY_MAGIC 0x31505254u /* TRP1 */
#define SMW_TIME_TRIAL_REPLAY_VERSION 1u
#define SMW_TIME_TRIAL_REPLAY_MAX_FRAMES (60u * 60u * 30u)

typedef struct SmwTimeTrialReplaySample {
  uint16_t player1, player2;
  int32_t x1, y1, x2, y2;
} SmwTimeTrialReplaySample;

typedef struct SmwTimeTrialReplayHeader {
  uint32_t magic, version;
  uint32_t level, players, count, checksum;
} SmwTimeTrialReplayHeader;

static SmwTimeTrialReplaySample *s_recording;
static size_t s_recording_count, s_recording_capacity;
static SmwTimeTrialReplaySample *s_ghost;
static size_t s_ghost_count;
static uint8_t s_ghost_level, s_ghost_players;
static bool s_ghost_loaded;
static char s_ghost_root[512];
static bool s_recording_failed;
static size_t s_playback_index;
static bool s_playback;
static bool s_replay_session;
static bool s_staff_recording_armed;
static SmwTimeTrialReplaySample *s_staff_ghost;
static size_t s_staff_ghost_count;
static uint8_t s_staff_ghost_level, s_staff_ghost_players;
static bool s_staff_ghost_loaded;
static char s_staff_ghost_root[512];

static bool s_enabled;
static char s_loaded_root[512];
static uint32_t s_best[SMW_TIME_TRIAL_LEVELS][SMW_TIME_TRIAL_PLAYER_TYPES];
static SmwTimeTrialRun s_run;

static void load_best_times(void) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return;
  if (strncmp(s_loaded_root, root, sizeof(s_loaded_root)) == 0) return;
  memset(s_best, 0, sizeof(s_best));
  if (snprintf(s_loaded_root, sizeof(s_loaded_root), "%s", root) >=
      (int)sizeof(s_loaded_root)) {
    s_loaded_root[0] = '\0';
    return;
  }
  char path[1024];
  if (snprintf(path, sizeof(path), "%s/%s", root, SMW_TIME_TRIAL_FILE) >=
      (int)sizeof(path)) return;

  FILE *file = fopen(path, "rb");
  if (!file) return;
  SmwTimeTrialFile data;
  size_t read = fread(&data, 1, sizeof(data), file);
  int trailing = fgetc(file);
  fclose(file);
  if (read != sizeof(data) || trailing != EOF ||
      data.magic != SMW_TIME_TRIAL_MAGIC ||
      data.version != SMW_TIME_TRIAL_VERSION) return;
  memcpy(s_best, data.best, sizeof(s_best));
}

static void save_best_times(void) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return;
  RtlEnsureSaveDir();

  char path[1024], temporary[1032];
  int length = snprintf(path, sizeof(path), "%s/%s", root, SMW_TIME_TRIAL_FILE);
  if (length < 0 || length >= (int)sizeof(path)) return;
  if (snprintf(temporary, sizeof(temporary), "%s.tmp", path) >=
      (int)sizeof(temporary)) return;

  SmwTimeTrialFile data;
  data.magic = SMW_TIME_TRIAL_MAGIC;
  data.version = SMW_TIME_TRIAL_VERSION;
  memcpy(data.best, s_best, sizeof(s_best));

  FILE *file = fopen(temporary, "wb");
  if (!file) return;
  bool written = fwrite(&data, 1, sizeof(data), file) == sizeof(data);
  if (fflush(file) != 0) written = false;
  if (fclose(file) != 0) written = false;
  if (!written || rename(temporary, path) != 0) remove(temporary);
}

static uint32_t replay_checksum(const SmwTimeTrialReplaySample *samples,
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

static bool replay_path(char *out, size_t capacity, uint8_t level,
                        uint8_t players, const char *suffix) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return false;
  int n = snprintf(out, capacity, "%s/time-trial-replay-v1-%02x-%u.dat%s",
      root, level, players, suffix ? suffix : "");
  return n > 0 && (size_t)n < capacity;
}

static bool staff_replay_path(char *out, size_t capacity, uint8_t level,
                              uint8_t players, const char *suffix) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return false;
  int n = snprintf(out, capacity,
      "%s/time-trial-staff-v1-%02x-%u.dat%s", root, level, players,
      suffix ? suffix : "");
  return n > 0 && (size_t)n < capacity;
}

static bool save_staff_replay(void) {
  if (!s_recording_count || !s_recording || s_recording_failed) return false;
  char path[1024], temporary[1032];
  if (!staff_replay_path(path, sizeof(path), s_run.level, s_run.players, "")) return false;
  if (snprintf(temporary, sizeof(temporary), "%s.tmp", path) >=
      (int)sizeof(temporary)) return false;
  SmwTimeTrialReplayHeader header = {
    SMW_TIME_TRIAL_REPLAY_MAGIC, SMW_TIME_TRIAL_REPLAY_VERSION,
    s_run.level, s_run.players, (uint32_t)s_recording_count,
    replay_checksum(s_recording, s_recording_count)
  };
  FILE *file = fopen(temporary, "wb");
  if (!file) return false;
  bool ok = fwrite(&header, sizeof(header), 1, file) == 1 &&
      fwrite(s_recording, sizeof(*s_recording), s_recording_count, file) ==
          s_recording_count;
  if (fflush(file) != 0) ok = false;
  if (fclose(file) != 0) ok = false;
  if (!ok || rename(temporary, path) != 0) {
    remove(temporary);
    return false;
  }
  s_staff_ghost_loaded = false;
  return true;
}

static void load_staff_ghost(uint8_t level, uint8_t players) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return;
  if (s_staff_ghost_loaded && s_staff_ghost_level == level &&
      s_staff_ghost_players == players && strcmp(s_staff_ghost_root, root) == 0) return;
  free(s_staff_ghost);
  s_staff_ghost = NULL;
  s_staff_ghost_count = 0;
  s_staff_ghost_loaded = false;
  if (snprintf(s_staff_ghost_root, sizeof(s_staff_ghost_root), "%s", root) >=
      (int)sizeof(s_staff_ghost_root)) {
    s_staff_ghost_root[0] = '\0';
    return;
  }
  s_staff_ghost_loaded = true;
  s_staff_ghost_level = level;
  s_staff_ghost_players = players;
  char path[1024];
  if (!staff_replay_path(path, sizeof(path), level, players, NULL)) return;
  FILE *file = fopen(path, "rb");
  if (!file) return;
  SmwTimeTrialReplayHeader header;
  bool valid = fread(&header, sizeof(header), 1, file) == 1 &&
      header.magic == SMW_TIME_TRIAL_REPLAY_MAGIC &&
      header.version == SMW_TIME_TRIAL_REPLAY_VERSION &&
      header.level == level && header.players == players &&
      header.count > 0 && header.count <= SMW_TIME_TRIAL_REPLAY_MAX_FRAMES;
  SmwTimeTrialReplaySample *samples = valid ?
      (SmwTimeTrialReplaySample *)malloc((size_t)header.count * sizeof(*samples)) : NULL;
  if (!samples) valid = false;
  if (valid) {
    valid = fread(samples, sizeof(*samples), header.count, file) == header.count &&
        fgetc(file) == EOF &&
        replay_checksum(samples, header.count) == header.checksum;
  }
  fclose(file);
  if (!valid) { free(samples); return; }
  s_staff_ghost = samples;
  s_staff_ghost_count = header.count;
}

static void clear_recording(void) {
  s_recording_count = 0;
  s_recording_failed = false;
  s_playback = false;
  s_replay_session = false;
  s_playback_index = 0;
}

static void load_ghost(uint8_t level, uint8_t players) {
  const char *root = RtlSaveRoot();
  if (!root || !*root) return;
  if (s_ghost_loaded && s_ghost_level == level && s_ghost_players == players &&
      strcmp(s_ghost_root, root) == 0) return;
  free(s_ghost);
  s_ghost = NULL;
  s_ghost_count = 0;
  s_ghost_loaded = false;
  if (snprintf(s_ghost_root, sizeof(s_ghost_root), "%s", root) >=
      (int)sizeof(s_ghost_root)) {
    s_ghost_root[0] = '\0';
    return;
  }
  s_ghost_loaded = true;
  s_ghost_level = level;
  s_ghost_players = players;
  char path[1024];
  if (!replay_path(path, sizeof(path), level, players, NULL)) return;
  FILE *file = fopen(path, "rb");
  if (!file) return;
  SmwTimeTrialReplayHeader header;
  bool valid = fread(&header, sizeof(header), 1, file) == 1 &&
      header.magic == SMW_TIME_TRIAL_REPLAY_MAGIC &&
      header.version == SMW_TIME_TRIAL_REPLAY_VERSION &&
      header.level == level && header.players == players &&
      header.count > 0 && header.count <= SMW_TIME_TRIAL_REPLAY_MAX_FRAMES;
  SmwTimeTrialReplaySample *samples = valid ?
      (SmwTimeTrialReplaySample *)malloc((size_t)header.count * sizeof(*samples)) : NULL;
  if (!samples) valid = false;
  if (valid) {
    valid = fread(samples, sizeof(*samples), header.count, file) == header.count &&
        fgetc(file) == EOF &&
        replay_checksum(samples, header.count) == header.checksum;
  }
  fclose(file);
  if (!valid) { free(samples); return; }
  s_ghost = samples;
  s_ghost_count = header.count;
}

static bool save_best_replay(void) {
  if (!s_recording_count || !s_recording || s_recording_failed) return false;
  char path[1024], temporary[1032];
  if (!replay_path(path, sizeof(path), s_run.level, s_run.players, "")) return false;
  if (snprintf(temporary, sizeof(temporary), "%s.tmp", path) >=
      (int)sizeof(temporary)) return false;
  SmwTimeTrialReplayHeader header = {
    SMW_TIME_TRIAL_REPLAY_MAGIC, SMW_TIME_TRIAL_REPLAY_VERSION,
    s_run.level, s_run.players, (uint32_t)s_recording_count,
    replay_checksum(s_recording, s_recording_count)
  };
  FILE *file = fopen(temporary, "wb");
  if (!file) return false;
  bool ok = fwrite(&header, sizeof(header), 1, file) == 1 &&
      fwrite(s_recording, sizeof(*s_recording), s_recording_count, file) ==
          s_recording_count;
  if (fflush(file) != 0) ok = false;
  if (fclose(file) != 0) ok = false;
  if (!ok || rename(temporary, path) != 0) {
    remove(temporary);
    return false;
  }
  free(s_ghost);
  s_ghost = NULL;
  s_ghost_count = 0;
  s_ghost_level = 0xff;
  s_ghost_loaded = false;
  load_ghost(s_run.level, s_run.players);
  return true;
}

static void clear_run(void) {
  memset(&s_run, 0, sizeof(s_run));
  clear_recording();
}

static void start_run(uint32_t frame, uint8_t level, unsigned players) {
  bool replay_session = s_replay_session;
  bool replay_playing = s_playback;
  size_t replay_index = s_playback_index;
  uint8_t roster = players == 2 ? 2 : 1;
  bool replay_matches = replay_session && level == s_ghost_level &&
      roster == s_ghost_players;
  load_best_times();
  clear_run();
  if (replay_matches) {
    s_replay_session = true;
    s_playback = replay_playing;
    /* The entry-frame input is injected before simulation advances. */
    s_playback_index = replay_index;
  } else {
    s_replay_session = false;
    s_playback = false;
    s_playback_index = 0;
  }
  s_run.started = true;
  s_run.level = level;
  s_run.players = players == 2 ? 2 : 1;
  s_run.start_frame = frame;
  s_run.last_frame = frame;
  load_ghost(level, s_run.players);
}

void SmwTimeTrialSetEnabled(bool enabled) {
  if (enabled) {
    load_best_times();
  } else {
    free(s_ghost);
    s_ghost = NULL;
    s_ghost_count = 0;
    s_ghost_loaded = false;
    free(s_staff_ghost);
    s_staff_ghost = NULL;
    s_staff_ghost_count = 0;
    s_staff_ghost_loaded = false;
  }
  s_enabled = enabled;
  if (!enabled) s_staff_recording_armed = false;
  clear_run();
}

bool SmwTimeTrialEnabled(void) { return s_enabled; }

void SmwTimeTrialResetRun(void) { clear_run(); }

void SmwTimeTrialBeginFrame(uint32_t frame, unsigned game_mode, bool paused,
    uint8_t goal_timer, uint8_t keyhole_timer, uint8_t level_id,
    uint8_t sublevel_count, unsigned players) {
  (void)paused; /* Pause frames remain part of the elapsed simulation time. */
  if (!s_enabled) return;

  if (s_run.started && frame < s_run.start_frame) clear_run();
  if (s_run.finished && frame < s_run.finish_frame) {
    s_run.finished = false;
    s_run.pending_commit = false;
    s_run.finish_frame = 0;
  }
  if (s_run.saw_level_exit && frame < s_run.exit_frame)
    s_run.saw_level_exit = false;

  if (game_mode != 0x14) {
    bool sublevel_load = game_mode >= 0x0f && game_mode <= 0x13 &&
        sublevel_count != 0;
    if (s_run.started && s_run.finished) {
      if (!s_run.saw_level_exit) {
        s_run.saw_level_exit = true;
        s_run.exit_frame = frame;
      }
      if (!s_playback) s_replay_session = false;
    } else if (s_run.started && !sublevel_load) {
      /* Keep the clock alive through in-level pipe/door room loading. */
      clear_run();
    }
    return;
  }

  if (s_run.saw_level_exit && frame > s_run.exit_frame) {
    start_run(frame, level_id, players);
  } else if (!s_run.started || s_run.level != level_id ||
             s_run.players != (players == 2 ? 2 : 1)) {
    start_run(frame, level_id, players);
  }

  s_run.last_frame = frame;
  if (!s_run.finished && (goal_timer != 0 || keyhole_timer != 0)) {
    s_run.finished = true;
    s_run.finish_frame = frame;
    s_run.pending_commit = true;
  }
}

void SmwTimeTrialEndFrame(void) {
  if (!s_enabled || !s_run.finished || !s_run.pending_commit) return;
  if (s_replay_session) {
    s_run.pending_commit = false;
    if (!s_playback) s_replay_session = false;
    return;
  }
  s_run.pending_commit = false;

  if (s_staff_recording_armed) {
    if (save_staff_replay()) s_staff_recording_armed = false;
  }

  unsigned player_index = s_run.players == 2 ? 1u : 0u;
  uint32_t elapsed = SmwTimeTrialElapsedFrames();
  uint32_t *best = &s_best[s_run.level][player_index];
  if (!*best || elapsed < *best) {
    /* Preserve the previous valid replay if recording or replacement fails.
     * Commit the corresponding best time only after the new replay is durable. */
    if (save_best_replay()) {
      *best = elapsed;
      save_best_times();
    }
  }
}

bool SmwTimeTrialRunning(void) {
  return s_enabled && s_run.started && !s_run.finished;
}

bool SmwTimeTrialFinished(void) {
  return s_enabled && s_run.started && s_run.finished;
}

uint32_t SmwTimeTrialElapsedFrames(void) {
  if (!s_run.started) return 0;
  uint32_t end = s_run.finished ? s_run.finish_frame : s_run.last_frame;
  return end - s_run.start_frame + 1u;
}

uint32_t SmwTimeTrialBestFrames(void) {
  if (!s_enabled || !s_run.started) return 0;
  unsigned player_index = s_run.players == 2 ? 1u : 0u;
  return s_best[s_run.level][player_index];
}

uint8_t SmwTimeTrialLevel(void) { return s_run.level; }
unsigned SmwTimeTrialPlayers(void) { return s_run.players; }

void SmwTimeTrialReplayRecordFrame(uint16_t player1, uint16_t player2,
    int32_t x1, int32_t y1, int32_t x2, int32_t y2) {
  if (!s_enabled || s_playback || s_replay_session || !s_run.started ||
      (!s_run.pending_commit && s_run.finished)) return;
  if (s_recording_count >= SMW_TIME_TRIAL_REPLAY_MAX_FRAMES) {
    s_recording_failed = true;
    return;
  }
  if (s_recording_count == s_recording_capacity) {
    size_t capacity = s_recording_capacity ? s_recording_capacity * 2u : 256u;
    if (capacity > SMW_TIME_TRIAL_REPLAY_MAX_FRAMES)
      capacity = SMW_TIME_TRIAL_REPLAY_MAX_FRAMES;
    SmwTimeTrialReplaySample *samples = (SmwTimeTrialReplaySample *)realloc(
        s_recording, capacity * sizeof(*samples));
    if (!samples) {
      s_recording_failed = true;
      return;
    }
    s_recording = samples;
    s_recording_capacity = capacity;
  }
  s_recording[s_recording_count++] = (SmwTimeTrialReplaySample){
    player1, player2, x1, y1, x2, y2
  };
}

bool SmwTimeTrialReplayAvailable(uint8_t level, unsigned players) {
  load_ghost(level, players == 2 ? 2 : 1);
  return s_ghost_count != 0;
}

bool SmwTimeTrialReplayStart(uint8_t level, unsigned players) {
  if (!s_enabled ||
      (s_run.started && !(s_run.finished && s_run.saw_level_exit))) return false;
  uint8_t roster = players == 2 ? 2 : 1;
  if (!s_ghost_loaded || s_ghost_level != level || s_ghost_players != roster)
    load_ghost(level, roster);
  if (!s_ghost_count) return false;
  s_playback_index = 0;
  s_playback = true;
  s_replay_session = true;
  s_recording_count = 0;
  return true;
}

bool SmwTimeTrialReplayNext(uint8_t level, unsigned players,
    uint16_t *player1, uint16_t *player2) {
  if (!s_playback) return false;
  if (level != s_ghost_level ||
      (players == 2 ? 2u : 1u) != s_ghost_players) {
    /* A different level/roster cancels the armed replay as a whole, so it
     * cannot suppress a legitimate personal-best recording. */
    s_playback = false;
    s_replay_session = false;
    s_playback_index = 0;
    return false;
  }
  if (s_playback_index >= s_ghost_count) {
    s_playback = false;
    return false;
  }
  const SmwTimeTrialReplaySample *sample = &s_ghost[s_playback_index++];
  if (player1) *player1 = sample->player1;
  if (player2) *player2 = sample->player2;
  if (s_playback_index >= s_ghost_count) s_playback = false;
  return true;
}

bool SmwTimeTrialReplayPlaying(void) { return s_playback; }

bool SmwTimeTrialStaffGhostArm(void) {
  if (!s_enabled || s_run.started) return false;
  s_recording_count = 0;
  s_recording_failed = false;
  s_staff_recording_armed = true;
  return true;
}

bool SmwTimeTrialStaffGhostAvailable(uint8_t level, unsigned players) {
  load_staff_ghost(level, players == 2 ? 2 : 1);
  return s_staff_ghost_count != 0;
}

bool SmwTimeTrialStaffGhostPosition(uint8_t level, unsigned players,
    uint32_t elapsed_frame, int32_t *x1, int32_t *y1, int32_t *x2, int32_t *y2) {
  uint8_t roster = players == 2 ? 2 : 1;
  load_staff_ghost(level, roster);
  if (!s_staff_ghost_count) return false;
  size_t index = elapsed_frame ? (size_t)(elapsed_frame - 1u) : 0u;
  if (index >= s_staff_ghost_count) index = s_staff_ghost_count - 1u;
  const SmwTimeTrialReplaySample *sample = &s_staff_ghost[index];
  if (x1) *x1 = sample->x1;
  if (y1) *y1 = sample->y1;
  if (x2) *x2 = sample->x2;
  if (y2) *y2 = sample->y2;
  return true;
}

bool SmwTimeTrialGhostPosition(uint32_t elapsed_frame, int32_t *x1,
    int32_t *y1, int32_t *x2, int32_t *y2) {
  if (!s_ghost_count) return false;
  size_t index = elapsed_frame ? (size_t)(elapsed_frame - 1u) : 0u;
  if (index >= s_ghost_count) index = s_ghost_count - 1u;
  const SmwTimeTrialReplaySample *sample = &s_ghost[index];
  if (x1) *x1 = sample->x1;
  if (y1) *y1 = sample->y1;
  if (x2) *x2 = sample->x2;
  if (y2) *y2 = sample->y2;
  return true;
}

void SmwTimeTrialFormatFrames(uint32_t frames, char out[10]) {
  if (!out) return;
  uint64_t centiseconds = ((uint64_t)frames * 100u + 30u) / 60u;
  uint64_t minutes = centiseconds / 6000u;
  uint64_t seconds = (centiseconds / 100u) % 60u;
  uint64_t fraction = centiseconds % 100u;
  if (minutes > 99u) {
    minutes = 99u;
    seconds = 59u;
    fraction = 99u;
  }
  (void)snprintf(out, 10, "%02llu:%02llu.%02llu",
      (unsigned long long)minutes, (unsigned long long)seconds,
      (unsigned long long)fraction);
}
