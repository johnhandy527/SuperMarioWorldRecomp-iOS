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
/* Capture and synchronously flush the current SRAM image to the app save root. */
int smw_ios_game_flush_sram(void);
/* UIKit presenter callback; pixels remain valid until the next callback. */
typedef void (*SmwIOSFrameCallback)(void *context, const uint8_t *pixels, size_t pitch, int width, int height);
void smw_ios_game_set_frame_callback(SmwIOSFrameCallback callback, void *context);
/* Framework native app entry: returns NULL until ROM configuration. */
const SnesIOSHostGame *snesrecomp_ios_game(void);

#ifdef __cplusplus
}
#endif
