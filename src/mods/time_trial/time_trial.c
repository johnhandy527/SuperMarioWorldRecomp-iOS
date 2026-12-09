#include "time_trial.h"

#include "common_rtl.h"

#include <stdio.h>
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

static void clear_run(void) {
  memset(&s_run, 0, sizeof(s_run));
}

static void start_run(uint32_t frame, uint8_t level, unsigned players) {
  load_best_times();
  clear_run();
  s_run.started = true;
  s_run.level = level;
  s_run.players = players == 2 ? 2 : 1;
  s_run.start_frame = frame;
  s_run.last_frame = frame;
}

void SmwTimeTrialSetEnabled(bool enabled) {
  if (enabled) load_best_times();
  s_enabled = enabled;
  clear_run();
}

bool SmwTimeTrialEnabled(void) { return s_enabled; }

void SmwTimeTrialResetRun(void) { clear_run(); }

void SmwTimeTrialBeginFrame(uint32_t frame, unsigned game_mode, bool paused,
    uint8_t goal_timer, uint8_t keyhole_timer, uint8_t level_id,
    unsigned players) {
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
    if (s_run.started && s_run.finished) {
      if (!s_run.saw_level_exit) {
        s_run.saw_level_exit = true;
        s_run.exit_frame = frame;
      }
    } else if (s_run.started) {
      /* Dying, abandoning, or returning to the overworld is not a result. */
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
  s_run.pending_commit = false;

  unsigned player_index = s_run.players == 2 ? 1u : 0u;
  uint32_t elapsed = SmwTimeTrialElapsedFrames();
  uint32_t *best = &s_best[s_run.level][player_index];
  if (!*best || elapsed < *best) {
    *best = elapsed;
    save_best_times();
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
