#include "smw_game_runtime.h"

#include <stdio.h>
#include <string.h>

#include "common_cpu_infra.h"
#include "common_rtl.h"
#include "snes/ppu.h"
#include "smw_renderer.h"
#include "smw_replay.h"
#include "mods/coop/coop_runtime.h"
#include "mods/time_trial/time_trial.h"
#include "mods/coop/coop_storage.h"
#include "mods/falcon/smw_falcon_presentation_runtime.h"
#include "post_mortem.h"
#include "foreign_controller.h"
#if SNESRECOMP_ENABLE_LUA
#include "lua_fire_stream.h"
#include "lua_bridge.h"
#endif

static bool storage_ready;

int smw_game_runtime_sram_read_allowed(void) { return storage_ready; }
int smw_game_runtime_sram_write_allowed(void) { return !SmwCoopEnabled(); }

static void smw_crash_section(FILE *file) {
  fprintf(file, "  \"smw\": {\"mode\": %u, \"init\": [%u,%u], \"sprites\": [",
      g_ram[0x100], g_ram[0x18000], g_ram[0x18001]);
  for (int i = 0; i < 12; ++i) fprintf(file, "%s%u", i ? "," : "", g_ram[0x9e + i]);
  fputs("], \"status\": [", file);
  for (int i = 0; i < 12; ++i) fprintf(file, "%s%u", i ? "," : "", g_ram[0x14c8 + i]);
  fputs("]},\n", file);
}

void smw_game_runtime_rom_loaded(const uint8_t *rom, size_t size) {
#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_init(g_ram, rom, (uint32_t)size);
#else
  (void)rom; (void)size;
#endif
}

void smw_game_runtime_machine_ready(void) {
  recomp_post_mortem_set_game_section(smw_crash_section);
  if (SmwCoopEnabled() && snes_foreign_active())
    Die("Native co-op cannot run with a character replacement. Choose Mario or turn native co-op off.");
#ifdef SMW_COOP_BUILD
  /* Only the default root: a replay keeps its own sandbox. */
  if (!strcmp(RtlSaveRoot(), "saves")) {
    RtlSetSaveRoot("saves/ips-coop");
    RtlEnsureSaveDir();
  }
  g_smw_video.enabled = false;
#endif
  SmwRendererInstallHooks();
  if (!SmwCoopInstallHooks()) Die("Unable to install native co-op guest hooks");
  storage_ready = SmwCoopPrepareStorage();
#if SNESRECOMP_ENABLE_LUA
  lua_bridge_set_game_command_handler(smw_fire_stream_command);
#endif
}

void smw_game_runtime_reset(void) {
  SmwCoopResetSession();
  SmwRendererResetScene();
}

void smw_game_runtime_shutdown(void) {
  if (SmwCoopEnabled()) SmwCoopStorageShutdown(SmwCoopStorageSelected());
}

void smw_game_runtime_begin_sim_frame(unsigned frame) {
  SmwTimeTrialBeginFrame(frame, g_ram[0x100], (g_ram[0x16] & 0x10) != 0,
      g_ram[0x1493], g_ram[0x1434], g_ram[0x13bf], g_ram[0x141a],
      SmwCoopPlayerCount() > 1 ? 2u : 1u);
  smw_falcon_presentation_prepare_ppu(g_ppu);
}

void smw_game_runtime_end_sim_frame(const uint8_t *pixels, unsigned frame) {
  (void)pixels; (void)frame;
  SmwTimeTrialEndFrame();
  SnesReplaySessionRendered();
}

int smw_game_runtime_draw_frame(uint8_t *dst, size_t pitch,
    const uint8_t *stock, int width, int height, double alpha) {
  (void)alpha;
  if (g_smw_video.enabled) SmwRendererDraw(dst, pitch, stock);
  else for (int y = 0; y < height; ++y) memcpy(dst + y * pitch, stock + y * 256 * 4, 256 * 4);
  smw_falcon_presentation_present(dst, pitch, width, height);
  if (g_smw_video.enabled) SmwRendererDiagnostics(stock, dst, pitch);
#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_draw(g_ppu, dst, pitch, width, height);
#endif
  return 1;
}

void smw_game_runtime_after_frame(void) {
#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_tick();
#endif
}
