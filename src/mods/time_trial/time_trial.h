#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Optional, frame-counted level time trial. Times are measured in admitted
 * simulation frames, never wall-clock time, so rollback replay is repeatable. */
void SmwTimeTrialSetEnabled(bool enabled);
bool SmwTimeTrialEnabled(void);
void SmwTimeTrialResetRun(void);
void SmwTimeTrialBeginFrame(uint32_t frame, unsigned game_mode, bool paused,
    uint8_t goal_timer, uint8_t keyhole_timer, uint8_t level_id,
    uint8_t sublevel_count, unsigned players);
void SmwTimeTrialEndFrame(void);
bool SmwTimeTrialRunning(void);
bool SmwTimeTrialFinished(void);
uint32_t SmwTimeTrialElapsedFrames(void);
uint32_t SmwTimeTrialBestFrames(void);
uint8_t SmwTimeTrialLevel(void);
unsigned SmwTimeTrialPlayers(void);
void SmwTimeTrialFormatFrames(uint32_t frames, char out[10]);

/* Best-run replay: frame inputs plus deterministic player-position ghost data. */
void SmwTimeTrialReplayRecordFrame(uint16_t player1, uint16_t player2,
    int32_t x1, int32_t y1, int32_t x2, int32_t y2);
bool SmwTimeTrialReplayAvailable(uint8_t level, unsigned players);
bool SmwTimeTrialReplayStart(uint8_t level, unsigned players);
bool SmwTimeTrialReplayNext(uint8_t level, unsigned players,
    uint16_t *player1, uint16_t *player2);
bool SmwTimeTrialReplayPlaying(void);
bool SmwTimeTrialGhostPosition(uint32_t elapsed_frame, int32_t *x1,
    int32_t *y1, int32_t *x2, int32_t *y2);

/* In-house staff ghost: arm a real run for capture, then race its saved trace. */
bool SmwTimeTrialStaffGhostArm(void);
bool SmwTimeTrialStaffGhostAvailable(uint8_t level, unsigned players);
bool SmwTimeTrialStaffGhostPosition(uint8_t level, unsigned players,
    uint32_t elapsed_frame, int32_t *x1, int32_t *y1, int32_t *x2, int32_t *y2);

#ifdef __cplusplus
}
#endif
