#include "smw_ios_game.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "common_cpu_infra.h"
#include "common_rtl.h"
#include "desktop/host_engine.h"
#include "mods/coop/coop_runtime.h"
#include "mods/coop/coop_storage.h"
#include "runner_input.h"
#include "rom_identity.h"
#include "snesrecomp_rom_identity.h"
#include "snes/ppu.h"
#include "smw_renderer.h"
#include "smw_rtl.h"
#include "smw_replay.h"
#include "mods/falcon/smw_falcon_presentation_runtime.h"

#if defined(SNESRECOMP_NET)
#include "netplay/snes_netplay.h"
#endif

#if defined(SNESRECOMP_NET_ROLLBACK)
#include "netplay/snes_netplay_rb.h"
#endif

#if SNESRECOMP_ENABLE_LUA
#include "lua_fire_stream.h"
#endif

extern const RtlGameInfo kSmwGameInfo;
extern void SmwRendererInstallHooks(void);

typedef struct SmwIOSGameContext {
  uint8_t *rom;
  uint32_t rom_size;
  char rom_path[2048];
  Snes *machine;
  int started;
  int boot_attempted;
  int rollback_callback_bound;
} SmwIOSGameContext;

static SmwIOSGameContext g_smw_ios_context;

#ifdef SMW_COOP_BUILD
#define SMW_IOS_DISPLAY_NAME "Super Mario World Co-op"
#else
#define SMW_IOS_DISPLAY_NAME "Super Mario World"
#endif

static void smw_ios_complete_raster_frame(bool replay);

#if defined(SNESRECOMP_NET_ROLLBACK)
static int smw_ios_execute_rollback_frame(uint32_t input_word, uint32_t tick) {
  (void)tick;
  /* Run the exact generated guest + raster path used by a rollback callback.
   * The framework has already restored the checkpoint and published this
   * tick's corrected pad row. */
  bool was_drawing = PpuSetPixelsRequested(false);
  SmwSetRollbackReplay(true);
  int advanced = SmwRunHostFrame(input_word);
  SmwSetRollbackReplay(false);
  if (advanced)
    smw_ios_complete_raster_frame(true);
  PpuSetPixelsRequested(was_drawing);
  return advanced;
}

static void smw_ios_rollback_frame(uint32_t input_word, uint32_t tick) {
  if (!smw_ios_execute_rollback_frame(input_word, tick)) {
    fprintf(stderr, "[SMW iOS] rollback replay frame was not admitted\\n");
    abort();
  }
}

#if defined(SMW_ROM_ROLLBACK_REPLAY_TEST)
int smw_ios_rom_replay_test_frame(uint32_t input_word, uint32_t tick) {
  return smw_ios_execute_rollback_frame(input_word, tick);
}
#endif

static int smw_ios_start(void *opaque) {
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->rom || !ctx->rom_size || !ctx->rom_path[0] || ctx->started || ctx->boot_attempted)
    return -1;

  /* The document picker supplies arbitrary user files. Preserve the desktop
   * host's required-ROM identity gate before any title initialization. */
  SnesRomFacts facts = {0};
  char explanation[512] = {0};
  if (snes_rom_identity_check_image(ctx->rom, ctx->rom_size, NULL, 0,
          SNESRECOMP_ROM_EXPECTED_SHA256, "Super Mario World", NULL,
          &facts, explanation, sizeof(explanation)) != kSnesRom_Ok) {
    fprintf(stderr, "[SMW iOS] %s\n",
            explanation[0] ? explanation : "ROM identity verification failed");
    return -1;
  }

#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_init(g_ram, ctx->rom, ctx->rom_size);
#endif

  /* This is the dedicated two-player iOS build: activate the same native SMW
   * co-op runtime that the desktop plugin activates before machine startup. */
  SmwCoopEnable(true);
  /* The current engine has no SnesFree/host teardown entry point. Do not
   * attempt a second SnesInit in this process, even if the first boot fails. */
  ctx->boot_attempted = 1;
  ctx->machine = snesrecomp_host_engine_boot(
      &kSmwGameInfo, ctx->rom_path, ctx->rom, ctx->rom_size);
  if (!ctx->machine) {
    SmwCoopEnable(false);
    return -1;
  }
  ctx->started = 1;

  /* These are the same title hooks used by the desktop game's ready()
   * callback. They install guest-side SMW instrumentation, not a desktop
   * window or renderer device. The native presenter is a separate host layer. */
  SmwRendererInstallHooks();
  if (!SmwCoopInstallHooks())
    return -1;
  /* false means the normal in-game player-count menu must select a namespace;
   * it is not a startup error. Existing selections are loaded here. */
  (void)SmwCoopPrepareStorage();
  SmwRendererResetScene();

#if defined(SNESRECOMP_NET_ROLLBACK)
  /* RtlGameInfo already carries SMW's state_save_extra, state_load_extra,
   * snapshot_guard_identity and snapshot_preflight hooks. This callback adds
   * the missing complete raster tick to the framework's rollback resimulator. */
  snes_netplay_rb_set_replay_frame(smw_ios_rollback_frame);
  ctx->rollback_callback_bound = 1;
#endif

  return 0;
}

static void smw_ios_complete_raster_frame(bool replay) {
  /* This is the second half of the generated game's frame driver. It must run
   * for both live and replayed ticks: Falcon's PPU preparation, SMW's H/V IRQ
   * and HDMA raster pass all affect deterministic guest state. The rollback
   * host suppresses pixels/audio; replay also skips recorder and stream
   * presentation notifications, which belong only to the displayed frame. */
  smw_falcon_presentation_prepare_ppu(g_ppu);
  if (g_rtl_game_info && g_rtl_game_info->draw_ppu_frame)
    g_rtl_game_info->draw_ppu_frame();
  if (replay)
    return;
  SnesReplaySessionRendered();
#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_tick();
#endif
}

static int smw_ios_run_frame(void *opaque, uint32_t player1, uint32_t player2) {
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->started || !ctx->machine)
    return SNES_IOS_FRAME_ERROR;

#if defined(SNESRECOMP_NET)
  if (snes_netplay_active()) {
    /* Each peer contributes the locally assigned virtual controller. The
     * netplay facade resolves both seats, publishes them, and selects either
     * delay admission or the rollback driver's admit path. */
    int local_player = snes_netplay_input_player();
    uint32_t local_word = local_player == 1 ? player2 : player1;
    snes_netplay_stage_local((uint16_t)(local_word & 0x0fffu));
    if (!snes_netplay_poll_admit())
      return SNES_IOS_FRAME_STALLED;

    uint32_t network_word = snes_netplay_published_inputs() |
        snes_netplay_active_mask();
    if (!SmwRunHostFrame(network_word))
      return SNES_IOS_FRAME_ERROR; /* an admitted network tick may not be dropped */

    smw_ios_complete_raster_frame(false);
    snes_netplay_finish_frame();
    return SNES_IOS_FRAME_ADVANCED;
  }
#endif

  uint32_t word = SnesInputPackSeat((uint16_t)(player1 & SNES_INPUT_SEAT_MASK), 0) |
      SnesInputPackSeat((uint16_t)(player2 & SNES_INPUT_SEAT_MASK), 1) |
      (3u << 30);
  if (!SmwRunHostFrame(word))
    return SNES_IOS_FRAME_STALLED;
  smw_ios_complete_raster_frame(false);
  return SNES_IOS_FRAME_ADVANCED;
}

static void smw_ios_stop(void *opaque) {
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->started)
    return;
#if defined(SNESRECOMP_NET_ROLLBACK)
  snes_netplay_rb_set_replay_frame(NULL);
  ctx->rollback_callback_bound = 0;
#endif
  if (SmwCoopEnabled() && SmwCoopStorageSelected())
    SmwCoopStorageShutdown(SmwCoopStorageSelected());
  SmwCoopEnable(false);
  ctx->started = 0;
  ctx->machine = NULL;
}

static const SnesIOSHostGame g_smw_ios_game = {
  .display_name = SMW_IOS_DISPLAY_NAME,
  .context = &g_smw_ios_context,
  .callbacks = {
    .start = smw_ios_start,
    .run_frame = smw_ios_run_frame,
    .stop = smw_ios_stop,
  },
};

int smw_ios_game_configure(uint8_t *rom, size_t rom_size, const char *rom_path,
                           const SnesIOSHostGame **out_game) {
  if (out_game) *out_game = NULL;
  if (!rom || !rom_size || rom_size > INT_MAX || !rom_path ||
      !rom_path[0] || !out_game || g_smw_ios_context.started || g_smw_ios_context.boot_attempted ||
      strlen(rom_path) >= sizeof(g_smw_ios_context.rom_path))
    return -1;

  memset(&g_smw_ios_context, 0, sizeof(g_smw_ios_context));
  g_smw_ios_context.rom = rom;
  g_smw_ios_context.rom_size = (uint32_t)rom_size;
  memcpy(g_smw_ios_context.rom_path, rom_path, strlen(rom_path) + 1);

  *out_game = &g_smw_ios_game;
  return 0;
}

int smw_ios_game_netplay_ready(void) {
#if defined(SNESRECOMP_NET_ROLLBACK)
  return g_smw_ios_context.started &&
      g_smw_ios_context.rollback_callback_bound &&
      SmwCoopRollbackReady() && SmwCoopPlayerCount() == 2;
#else
  return 0;
#endif
}

const SnesIOSHostGame *snesrecomp_ios_game(void) {
  if (!g_smw_ios_context.rom || !g_smw_ios_context.rom_size ||
      !g_smw_ios_context.rom_path[0])
    return NULL;
  return &g_smw_ios_game;
}
