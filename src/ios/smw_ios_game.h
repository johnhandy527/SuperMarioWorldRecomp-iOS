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
#if defined(SMW_ROM_ROLLBACK_REPLAY_TEST)
/* Runs the same generated guest/raster callback used by netplay resimulation. */
int smw_ios_rom_replay_test_frame(uint32_t input_word, uint32_t tick);
#endif
/* Framework SDL/native app entry: returns NULL until ROM configuration. */
const SnesIOSHostGame *snesrecomp_ios_game(void);

#ifdef __cplusplus
}
#endif
