#include "smw_ios_game.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#include "common_cpu_infra.h"
#include "snes/snes.h"
#include "common_rtl.h"
#include "desktop/host_engine.h"
#include "host_paths.h"
#include "mods/coop/coop_runtime.h"
#include "mods/coop/coop_storage.h"
#include "runner_input.h"
#include "rom_identity.h"
#include "snesrecomp_rom_identity.h"
#include "snes/ppu.h"
#include "smw_renderer.h"
#include "smw_replay.h"
#include "mods/falcon/smw_falcon_presentation_runtime.h"

#ifdef SMW_COOP_BUILD
#include "coop_patch.h"
#endif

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
#ifdef SMW_COOP_BUILD
  int patched_rom_owned;
#endif
} SmwIOSGameContext;

static SmwIOSGameContext g_smw_ios_context;
static uint32_t g_smw_ios_stock_frame[256 * 224];
static uint32_t g_smw_ios_present_frame[256 * 224];
static SmwIOSFrameCallback g_smw_ios_frame_callback;
static void *g_smw_ios_frame_context;
extern Ppu *g_ppu;

#ifdef SMW_COOP_BUILD
#define SMW_IOS_DISPLAY_NAME "Super Mario World Co-op"
#else
#define SMW_IOS_DISPLAY_NAME "Super Mario World"
#endif

#if defined(SNESRECOMP_NET_ROLLBACK)
static void smw_ios_rollback_frame(uint32_t input_word, uint32_t tick) {
  (void)tick;
  /* Match the desktop rollback callback: execute the complete deterministic
   * guest tick, including raster IRQ/HDMA work, while the rollback engine has
   * already suppressed audio and the live SNES renderer. */
  bool was_drawing = PpuSetPixelsRequested(false);
  (void)snesrecomp_host_engine_run_frame(input_word);
  if (g_ppu) smw_falcon_presentation_prepare_ppu(g_ppu);
  if (g_rtl_game_info && g_rtl_game_info->draw_ppu_frame && g_ppu) {
    PpuBeginDrawing(g_ppu, (uint8_t *)g_smw_ios_stock_frame,
                    256u * sizeof(uint32_t), kPpuRenderFlags_NewRenderer);
    g_rtl_game_info->draw_ppu_frame();
  }
  PpuSetPixelsRequested(was_drawing);
}
#endif

#ifdef SMW_COOP_BUILD
#if defined(__APPLE__) && TARGET_OS_IPHONE
/* iOS app bundles are read-only. Keep SRAM, co-op metadata, and savestates
 * in the app container's persistent Application Support directory. This
 * runs before SnesInit so the initial SRAM read uses the same root. */
static int smw_ios_prepare_persistent_save_root(void) {
  const char *home = getenv("HOME");
  char base[RTL_SAVE_ROOT_MAX];
  char probe[RTL_SAVE_PATH_MAX];
  if (!home || home[0] != '/' ||
      snprintf(base, sizeof(base),
               "%s/Library/Application Support/SuperMarioWorldCoop/saves",
               home) >= (int)sizeof(base)) {
    fprintf(stderr, "[SMW iOS] Could not resolve the app's persistent save directory\n");
    return 0;
  }
  if (!RtlSetSaveBaseRoot(base)) {
    fprintf(stderr, "[SMW iOS] Could not configure the persistent save root\n");
    return 0;
  }
  RtlSetSaveRoot("saves/ips-coop");
  if (strncmp(RtlSaveRoot(), base, strlen(base)) != 0 ||
      strstr(RtlSaveRoot(), "/ips-coop") == NULL) {
    fprintf(stderr, "[SMW iOS] Co-op save root escaped the app data directory\n");
    return 0;
  }
  RtlEnsureSaveDir();
  if (snprintf(probe, sizeof(probe), "%s/.ios_write_probe", RtlSaveRoot()) >=
      (int)sizeof(probe)) {
    fprintf(stderr, "[SMW iOS] Persistent save probe path is too long\n");
    return 0;
  }
  FILE *file = fopen(probe, "wb");
  if (!file) {
    fprintf(stderr, "[SMW iOS] Persistent save directory is not writable: %s\n",
            RtlSaveRoot());
    return 0;
  }
  int ok = fclose(file) == 0;
  remove(probe);
  if (!ok) {
    fprintf(stderr, "[SMW iOS] Could not close persistent save probe\n");
    return 0;
  }
  fprintf(stderr, "[SMW iOS] Persistent co-op saves: %s\n", RtlSaveRoot());
  return 1;
}
#else
static int smw_ios_prepare_persistent_save_root(void) {
  /* Non-iOS builds retain the established desktop-relative save policy. */
  if (!strcmp(RtlSaveRoot(), "saves"))
    RtlSetSaveRoot("saves/ips-coop");
  RtlEnsureSaveDir();
  return RtlSaveRoot()[0] != '\0';
}
#endif
#endif

static int smw_ios_start(void *opaque) {
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->rom || !ctx->rom_size || !ctx->rom_path[0] || ctx->started || ctx->boot_attempted)
    return -1;

  /* The document picker supplies arbitrary user files. Verify the stock image
   * before applying the title's committed co-op patch, just like desktop. */
  SnesRomFacts facts = {0};
  char explanation[512] = {0};
  if (snes_rom_identity_check_image(ctx->rom, ctx->rom_size, NULL, 0,
          SNESRECOMP_ROM_EXPECTED_SHA256, "Super Mario World", NULL,
          &facts, explanation, sizeof(explanation)) != kSnesRom_Ok) {
    fprintf(stderr, "[SMW iOS] %s\n",
            explanation[0] ? explanation : "ROM identity verification failed");
    return -1;
  }

  /* Establish and probe the writable persistent root before patch allocation,
   * SnesInit, initial SRAM access, or co-op storage discovery. */
#ifdef SMW_COOP_BUILD
  if (!smw_ios_prepare_persistent_save_root())
    return -1;
#endif

#ifdef SMW_COOP_BUILD
  /* CoopApplyPatch owns and frees its input allocation on success. The ROM
   * picker owns ctx->rom, so patch a private copy and retain the resulting
   * cartridge for the lifetime of the machine. */
  uint8_t *patched_rom = (uint8_t *)malloc((size_t)ctx->rom_size);
  if (!patched_rom) {
    fprintf(stderr, "[SMW iOS] Could not allocate the co-op ROM image\n");
    return -1;
  }
  memcpy(patched_rom, ctx->rom, (size_t)ctx->rom_size);

  size_t patched_size = (size_t)ctx->rom_size;
  char patch_path[2048] = {0};
  if (!snesrecomp_install_dir_path("assets/patches/smw_coop.ips",
                                   patch_path, sizeof(patch_path))) {
    fprintf(stderr, "[SMW iOS] Could not resolve assets/patches/smw_coop.ips\n");
    free(patched_rom);
    return -1;
  }
  if (!CoopApplyPatch(&patched_rom, &patched_size, patch_path)) {
    fprintf(stderr, "[SMW iOS] Could not apply the verified co-op IPS patch: %s\n",
            patch_path);
    free(patched_rom);
    return -1;
  }
  if (patched_size > UINT32_MAX) {
    fprintf(stderr, "[SMW iOS] Patched ROM exceeds the engine size limit\n");
    free(patched_rom);
    return -1;
  }
  ctx->rom = patched_rom;
  ctx->rom_size = (uint32_t)patched_size;
  ctx->patched_rom_owned = 1;
#endif

#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_init(g_ram, ctx->rom, ctx->rom_size);
#endif

  /* This is the dedicated two-player iOS build: activate the same native SMW
   * co-op runtime that the desktop plugin activates before machine startup. */
  SmwCoopEnable(true);
  g_smw_video.enabled = false;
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

  /* Install the same guest-side SMW instrumentation used by desktop ready().
   * The UIKit presenter binds its own frame surface in smw_ios_complete_raster_frame. */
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

static void smw_ios_complete_raster_frame(void) {
  /* draw_ppu_frame is the guest raster pass: SMW's H/V IRQ and HDMA work must
   * run once per simulated frame even before the native surface is presented. */
  smw_falcon_presentation_prepare_ppu(g_ppu);
  if (g_ppu && g_rtl_game_info && g_rtl_game_info->draw_ppu_frame) {
    PpuBeginDrawing(g_ppu, (uint8_t *)g_smw_ios_stock_frame,
                    256u * sizeof(uint32_t), kPpuRenderFlags_NewRenderer);
    g_rtl_game_info->draw_ppu_frame();
  }
  SnesReplaySessionRendered();
#if SNESRECOMP_ENABLE_LUA
  smw_fire_stream_tick();
#endif
}

static void smw_ios_present_frame(void *opaque) {
  (void)opaque;
  if (!g_smw_ios_frame_callback || !g_smw_ios_context.started)
    return;
  memcpy(g_smw_ios_present_frame, g_smw_ios_stock_frame,
         sizeof(g_smw_ios_present_frame));
  smw_falcon_presentation_present((uint8_t *)g_smw_ios_present_frame,
                                  256u * sizeof(uint32_t), 256, 224);
  g_smw_ios_frame_callback(g_smw_ios_frame_context,
      (const uint8_t *)g_smw_ios_present_frame,
      256u * sizeof(uint32_t), 256, 224);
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
    if (!snesrecomp_host_engine_run_frame(network_word))
      return SNES_IOS_FRAME_ERROR; /* an admitted network tick may not be dropped */

    smw_ios_complete_raster_frame();
    snes_netplay_finish_frame();
    return SNES_IOS_FRAME_ADVANCED;
  }
#endif

  uint32_t word = SnesInputPackSeat((uint16_t)(player1 & SNES_INPUT_SEAT_MASK), 0) |
      SnesInputPackSeat((uint16_t)(player2 & SNES_INPUT_SEAT_MASK), 1) |
      (3u << 30);
  if (!snesrecomp_host_engine_run_frame(word))
    return SNES_IOS_FRAME_STALLED;
  smw_ios_complete_raster_frame();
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
    .present = smw_ios_present_frame,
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

int smw_ios_game_flush_sram(void) {
#ifdef SMW_COOP_BUILD
  if (!SmwCoopEnabled() || !SmwCoopStorageSelected())
    return 1;
  if (!SmwCoopQueueStorage())
    return 0;
  return SmwCoopFinishStorage() ? 1 : 0;
#else
  return 1;
#endif
}

int smw_ios_game_netplay_ready(void) {
#if defined(SNESRECOMP_NET_ROLLBACK)
  return g_smw_ios_context.started &&
      g_smw_ios_context.rollback_callback_bound &&
      SmwCoopActive() && SmwCoopPlayerCount() == 2;
#else
  return 0;
#endif
}

void smw_ios_game_set_frame_callback(SmwIOSFrameCallback callback, void *context) {
  g_smw_ios_frame_callback = callback;
  g_smw_ios_frame_context = context;
}

const SnesIOSHostGame *snesrecomp_ios_game(void) {
  if (!g_smw_ios_context.rom || !g_smw_ios_context.rom_size ||
      !g_smw_ios_context.rom_path[0])
    return NULL;
  return &g_smw_ios_game;
}
