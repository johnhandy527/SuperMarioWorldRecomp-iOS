#pragma once

#include <stddef.h>
#include <stdint.h>

#include "ios/ios_host.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Configure the SMW-specific iOS game descriptor with a caller-owned ROM
 * image. The image must remain alive through host startup; the engine loads
 * its cartridge from these bytes. rom_path is copied and is used for MSU-1
 * sidecar/resource resolution.
 *
 * The returned descriptor is process-global and supports one machine boot per
 * process; the engine does not yet expose a safe machine teardown operation. The iOS document picker / app owns ROM acquisition.
 */
int smw_ios_game_configure(uint8_t *rom, size_t rom_size, const char *rom_path,
                           const SnesIOSHostGame **out_game);
/* True only after the two-player native co-op roster is selected and the
 * rollback replay callback has been registered for this machine. */
int smw_ios_game_netplay_ready(void);
/* Set the live on-screen controller word for seat 0 or 1 (12 SNES buttons). */
void smw_ios_game_set_touch_input(unsigned player, uint16_t buttons);
/* Set the live external-controller word for seat 0 or 1 (12 SNES buttons). */
void smw_ios_game_set_controller_input(unsigned player, uint16_t buttons);
/* Time Trial is selected before boot; results are frame-counted and local. */
void smw_ios_game_set_time_trial_enabled(int enabled);
int smw_ios_game_time_trial_status(uint32_t *elapsed_frames,
    uint32_t *best_frames, int *running, int *finished);
int smw_ios_game_time_trial_replay_available(void);
int smw_ios_game_time_trial_replay_start(void);
int smw_ios_game_time_trial_replay_playing(void);
int smw_ios_game_time_trial_staff_ghost_arm(void);
int smw_ios_game_time_trial_staff_ghost_available(void);
void smw_ios_game_time_trial_select_staff_ghost(int selected);
int smw_ios_game_time_trial_ghost_delta(int32_t *dx1, int32_t *dy1,
    int32_t *dx2, int32_t *dy2);
/* Framework SDL/native app entry: returns NULL until ROM configuration. */
const SnesIOSHostGame *snesrecomp_ios_game(void);

#ifdef __cplusplus
}
#endif
