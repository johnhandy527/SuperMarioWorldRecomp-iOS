#include "mods/time_trial/time_trial.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *test_save_root = "/tmp/smw-time-trial-test";

const char *RtlSaveRoot(void) { return test_save_root; }
void RtlEnsureSaveDir(void) { (void)mkdir(test_save_root, 0755); }

static void frame(uint32_t tick, unsigned mode, uint8_t goal, uint8_t keyhole,
                  uint8_t level, unsigned players) {
  SmwTimeTrialBeginFrame(tick, mode, false, goal, keyhole, level, 0, players);
}

static void sublevel_frame(uint32_t tick, unsigned mode, uint8_t level,
                           uint8_t sublevel_count) {
  SmwTimeTrialBeginFrame(tick, mode, false, 0, 0, level, sublevel_count, 1);
}

int main(void) {
  (void)mkdir(test_save_root, 0755);
  char best_path[256], replay_path[256];
  char reload_replay_path[256];
  (void)snprintf(best_path, sizeof(best_path), "%s/time-trial-best-v1.dat", test_save_root);
  (void)snprintf(replay_path, sizeof(replay_path),
      "%s/time-trial-replay-v1-29-1.dat", test_save_root);
  (void)unlink(best_path);
  (void)unlink(replay_path);
  (void)unlink("/tmp/smw-time-trial-test/time-trial-best-v1.dat.tmp");

  SmwTimeTrialSetEnabled(false);
  frame(10, 0x14, 0, 0, 0x29, 1);
  assert(!SmwTimeTrialRunning());

  SmwTimeTrialSetEnabled(true);
  frame(100, 0x14, 0, 0, 0x29, 1);
  assert(SmwTimeTrialRunning());
  SmwTimeTrialReplayRecordFrame(0x001, 0x002, 100, 200, 0, 0);
  frame(159, 0x14, 0, 0, 0x29, 1);
  SmwTimeTrialReplayRecordFrame(0x003, 0x004, 110, 205, 0, 0);
  assert(SmwTimeTrialElapsedFrames() == 60);
  frame(160, 0x14, 1, 0, 0x29, 1);
  SmwTimeTrialReplayRecordFrame(0x005, 0x006, 120, 210, 0, 0);
  assert(SmwTimeTrialFinished());
  assert(SmwTimeTrialElapsedFrames() == 61);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialBestFrames() == 61);
  assert(SmwTimeTrialReplayAvailable(0x29, 1));
  int32_t ghost_x = 0, ghost_y = 0;
  assert(SmwTimeTrialGhostPosition(2, &ghost_x, &ghost_y, NULL, NULL));
  assert(ghost_x == 110 && ghost_y == 205);
  SmwTimeTrialResetRun();
  assert(SmwTimeTrialReplayStart(0x29, 1));
  uint16_t replay_p1 = 0, replay_p2 = 0;
  assert(SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x001 && replay_p2 == 0x002);
  assert(SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x003 && replay_p2 == 0x004);
  assert(SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x005 && replay_p2 == 0x006);
  assert(!SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  SmwTimeTrialResetRun();
  /* Arming from the overworld carries into level start and resumes after the
   * transition frame that the live game has already consumed. */
  assert(SmwTimeTrialReplayStart(0x29, 1));
  /* Sample zero is consumed on the transition frame before level mode 0x14. */
  assert(SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x001 && replay_p2 == 0x002);
  frame(180, 0x14, 0, 0, 0x29, 1);
  assert(SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x003 && replay_p2 == 0x004);
  assert(SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x005 && replay_p2 == 0x006);
  assert(!SmwTimeTrialReplayNext(0x29, 1, &replay_p1, &replay_p2));
  SmwTimeTrialResetRun();

  /* Reload the saved file from a fresh save namespace to exercise disk persistence. */
  const char *reload_root = "/tmp/smw-time-trial-reload";
  (void)mkdir(reload_root, 0755);
  char reload_path[256];
  (void)snprintf(reload_path, sizeof(reload_path), "%s/time-trial-best-v1.dat", reload_root);
  (void)snprintf(reload_replay_path, sizeof(reload_replay_path),
      "%s/time-trial-replay-v1-29-1.dat", reload_root);
  (void)unlink(reload_path);
  (void)unlink(reload_replay_path);
  assert(rename(best_path, reload_path) == 0);
  assert(rename(replay_path, reload_replay_path) == 0);
  SmwTimeTrialSetEnabled(false);
  test_save_root = reload_root;
  SmwTimeTrialSetEnabled(true);
  assert(SmwTimeTrialReplayAvailable(0x29, 1));
  assert(SmwTimeTrialGhostPosition(2, &ghost_x, &ghost_y, NULL, NULL));
  assert(ghost_x == 110 && ghost_y == 205);
  frame(200, 0x14, 0, 0, 0x29, 1);
  assert(SmwTimeTrialBestFrames() == 61);
  SmwTimeTrialReplayRecordFrame(0x009, 0x00a, 130, 220, 0, 0);
  frame(249, 0x14, 1, 0, 0x29, 1);
  SmwTimeTrialReplayRecordFrame(0x00b, 0x00c, 140, 225, 0, 0);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialBestFrames() == 50);

  /* A corrected rollback frame retracts a predicted finish before committing. */
  SmwTimeTrialResetRun();
  frame(300, 0x14, 0, 0, 0x29, 1);
  SmwTimeTrialReplayRecordFrame(0x001, 0x002, 100, 200, 0, 0);
  frame(320, 0x14, 0, 0, 0x29, 1);
  SmwTimeTrialReplayRecordFrame(0x003, 0x004, 110, 205, 0, 0);
  frame(321, 0x14, 1, 0, 0x29, 1);
  assert(SmwTimeTrialFinished());
  frame(320, 0x14, 0, 0, 0x29, 1);
  assert(SmwTimeTrialRunning());
  assert(SmwTimeTrialElapsedFrames() == 21);
  frame(321, 0x14, 0, 0, 0x29, 1);
  frame(330, 0x14, 1, 0, 0x29, 1);
  SmwTimeTrialReplayRecordFrame(0x005, 0x006, 120, 210, 0, 0);
  assert(SmwTimeTrialElapsedFrames() == 31);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialBestFrames() == 31);

  /* Two-player cooperative times have their own personal-best slot. */
  SmwTimeTrialResetRun();
  frame(400, 0x14, 0, 0, 0x29, 2);
  SmwTimeTrialReplayRecordFrame(0x101, 0x202, 1000, 2000, 3000, 4000);
  frame(459, 0x14, 1, 0, 0x29, 2);
  SmwTimeTrialReplayRecordFrame(0x303, 0x404, 1010, 2010, 3010, 4010);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialBestFrames() == 60);
  assert(SmwTimeTrialPlayers() == 2);
  assert(SmwTimeTrialReplayAvailable(0x29, 2));
  assert(SmwTimeTrialGhostPosition(2, &ghost_x, &ghost_y, NULL, NULL));
  assert(ghost_x == 1010 && ghost_y == 2010);
  SmwTimeTrialResetRun();
  assert(SmwTimeTrialReplayStart(0x29, 2));
  assert(SmwTimeTrialReplayNext(0x29, 2, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x101 && replay_p2 == 0x202);
  assert(SmwTimeTrialReplayNext(0x29, 2, &replay_p1, &replay_p2));
  assert(replay_p1 == 0x303 && replay_p2 == 0x404);
  assert(!SmwTimeTrialReplayNext(0x29, 2, &replay_p1, &replay_p2));
  SmwTimeTrialResetRun();

  /* A keyhole completes a run; abandoning a level does not. */
  SmwTimeTrialResetRun();
  frame(500, 0x14, 0, 0, 0x2a, 1);
  frame(509, 0x14, 0, 1, 0x2a, 1);
  assert(SmwTimeTrialFinished());
  assert(SmwTimeTrialElapsedFrames() == 10);
  SmwTimeTrialEndFrame();

  SmwTimeTrialResetRun();
  frame(600, 0x14, 0, 0, 0x2b, 1);
  frame(601, 0x0b, 0, 0, 0x2b, 1);
  assert(!SmwTimeTrialRunning());
  frame(700, 0x14, 0, 0, 0x2b, 1);
  assert(SmwTimeTrialBestFrames() == 0);

  /* A pipe/door room transition must not restart or discard the clock. */
  SmwTimeTrialResetRun();
  frame(900, 0x14, 0, 0, 0x2d, 1);
  SmwTimeTrialReplayRecordFrame(0x001, 0x002, 300, 400, 0, 0);
  sublevel_frame(905, 0x0f, 0x2d, 1);
  sublevel_frame(908, 0x12, 0x2d, 1);
  sublevel_frame(910, 0x14, 0x2d, 1);
  assert(SmwTimeTrialRunning());
  assert(SmwTimeTrialElapsedFrames() == 11);
  frame(919, 0x14, 1, 0, 0x2d, 1);
  SmwTimeTrialReplayRecordFrame(0x003, 0x004, 320, 410, 0, 0);
  assert(SmwTimeTrialElapsedFrames() == 20);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialBestFrames() == 20);

  /* An armed replay for another level must not suppress this level's PB. */
  SmwTimeTrialResetRun();
  assert(SmwTimeTrialReplayStart(0x29, 1));
  frame(1000, 0x14, 0, 0, 0x2e, 1);
  SmwTimeTrialReplayRecordFrame(0x055, 0x066, 700, 800, 0, 0);
  frame(1009, 0x14, 1, 0, 0x2e, 1);
  SmwTimeTrialReplayRecordFrame(0x077, 0x088, 720, 810, 0, 0);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialBestFrames() == 10);

  /* Staff ghosts are captured only after explicitly arming a real in-game run.
   * Their data lives in a separate per-level/per-roster file from personal bests. */
  char staff_path[256];
  (void)snprintf(staff_path, sizeof(staff_path),
      "%s/time-trial-staff-v1-2c-1.dat", test_save_root);
  (void)unlink(staff_path);
  SmwTimeTrialResetRun();
  assert(SmwTimeTrialStaffGhostArm());
  frame(800, 0x14, 0, 0, 0x2c, 1);
  SmwTimeTrialReplayRecordFrame(0x011, 0x022, 500, 600, 0, 0);
  frame(809, 0x14, 1, 0, 0x2c, 1);
  SmwTimeTrialReplayRecordFrame(0x033, 0x044, 520, 610, 0, 0);
  SmwTimeTrialEndFrame();
  assert(SmwTimeTrialStaffGhostAvailable(0x2c, 1));
  int32_t staff_x = 0, staff_y = 0;
  assert(SmwTimeTrialStaffGhostPosition(0x2c, 1, 2,
      &staff_x, &staff_y, NULL, NULL));
  assert(staff_x == 520 && staff_y == 610);
  assert(SmwTimeTrialStaffGhostPosition(0x2c, 1, 1,
      &staff_x, &staff_y, NULL, NULL));
  assert(staff_x == 500 && staff_y == 600);

  char formatted[10];
  SmwTimeTrialFormatFrames(60, formatted);
  assert(strcmp(formatted, "00:01.00") == 0);
  SmwTimeTrialFormatFrames(61, formatted);
  assert(strcmp(formatted, "00:01.02") == 0);

  SmwTimeTrialSetEnabled(false);
  puts("Time Trial frame clock, rollback correction, best persistence, and formatting passed.");
  return 0;
}
