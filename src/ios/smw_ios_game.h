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
/* Configure the per-device JSONL rollback trace in the app's Documents directory. */
void smw_ios_game_configure_telemetry(const char *path, const char *role,
                                      const char *session_id);
int smw_ios_game_start_direct_ip_netplay(int is_host, const char *peer_host, uint16_t tcp_port);
void smw_ios_game_stop_direct_ip_netplay(void);
int smw_ios_game_netplay_connected(void);
int smw_ios_game_netplay_rollback_active(void);
/* Set the live on-screen controller word for seat 0 or 1 (12 SNES buttons). */
void smw_ios_game_set_touch_input(unsigned player, uint16_t buttons);
/* Set the live external-controller word for seat 0 or 1 (12 SNES buttons). */
void smw_ios_game_set_controller_input(unsigned player, uint16_t buttons);
/* Framework SDL/native app entry: returns NULL until ROM configuration. */
const SnesIOSHostGame *snesrecomp_ios_game(void);

#ifdef __cplusplus
}
#endif
