#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Platform-neutral SMW title lifecycle and completed-frame work.  The caller
 * owns host policy (window/configuration, pacing, and presentation device). */
int smw_game_runtime_sram_read_allowed(void);
int smw_game_runtime_sram_write_allowed(void);
void smw_game_runtime_rom_loaded(const uint8_t *rom, size_t size);
void smw_game_runtime_machine_ready(void);
void smw_game_runtime_reset(void);
void smw_game_runtime_shutdown(void);
void smw_game_runtime_begin_sim_frame(unsigned frame);
void smw_game_runtime_end_sim_frame(const uint8_t *pixels, unsigned frame);
int smw_game_runtime_draw_frame(uint8_t *dst, size_t pitch,
    const uint8_t *stock, int width, int height, double alpha);
void smw_game_runtime_after_frame(void);

#ifdef __cplusplus
}
#endif
