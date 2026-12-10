#include "smw_ios_game.h"

#include <limits.h>
#include <stdio.h>
#include <string.h>

#include "smw_game_runtime.h"
#include "common_cpu_infra.h"
#include "common_rtl.h"
#include "desktop/host_engine.h"
#include "mods/coop/coop_runtime.h"
#include "mods/coop/coop_guest.h"
#include "mods/time_trial/time_trial.h"
#include "mods/coop/coop_storage.h"
#include "runner_input.h"
#include "rom_identity.h"
#include "snesrecomp_rom_identity.h"
#include "snes/ppu.h"
#if defined(__APPLE__)
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include "SMWMetalRenderer.h"
#define SMW_IOS_HAS_METAL_PRESENTER 1
#endif
#endif
#ifndef SMW_IOS_HAS_METAL_PRESENTER
#define SMW_IOS_HAS_METAL_PRESENTER 0
#endif

#if defined(SNESRECOMP_NET)
#include "netplay/snes_netplay.h"
#endif

#if defined(SNESRECOMP_NET_ROLLBACK)
#include "netplay/snes_netplay_rb.h"
#endif


extern const RtlGameInfo kSmwGameInfo;
extern void SmwRendererInstallHooks(void);

typedef struct SmwIOSGameContext {
  uint8_t *rom;
  uint32_t rom_size;
  char rom_path[2048];
  Snes *machine;
  /* Next live simulation tick when running offline. Online sessions take
   * their authoritative tick from the netplay session before admission. */
  uint32_t simulation_tick;
  int started;
  int boot_attempted;
  int rollback_callback_bound;
} SmwIOSGameContext;

static SmwIOSGameContext g_smw_ios_context;
static uint16_t g_smw_ios_touch_input[2];
static uint16_t g_smw_ios_controller_input[2];
static uint8_t g_smw_ios_pixels[256u * 224u * 4u];
static int g_smw_ios_staff_ghost_selected;

#ifdef SMW_COOP_BUILD
#define SMW_IOS_DISPLAY_NAME "Super Mario World Co-op"
#else
#define SMW_IOS_DISPLAY_NAME "Super Mario World"
#endif

#if defined(SNESRECOMP_NET_ROLLBACK)
static void smw_ios_raster_pass(uint32_t frame);
static void smw_ios_complete_raster_frame(uint32_t frame, uint16_t player1, uint16_t player2);

static void smw_ios_rollback_frame(uint32_t input_word, uint32_t tick) {
  /* Use exactly the same title-frame hooks and raster boundary as live
   * execution. The rollback engine has already suppressed presentation and
   * audio; tick is the driver's authoritative frame identity. */
  bool was_drawing = PpuSetPixelsRequested(false);
  (void)snesrecomp_host_engine_run_frame(input_word);
  smw_ios_raster_pass(tick);
  PpuSetPixelsRequested(was_drawing);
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

  smw_game_runtime_rom_loaded(ctx->rom, ctx->rom_size);

  /* This is the dedicated two-player iOS build: activate the same native SMW
   * co-op runtime that the desktop plugin activates before machine startup. */
  SmwCoopEnable(true);
  SmwTimeTrialResetRun();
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

  /* Bind the host-owned 256x224 field before the guest raster callback. */
  if (!g_ppu) return -1;
  PpuBeginDrawing(g_ppu, g_smw_ios_pixels, 256u * 4u, 0);

  /* Run the same platform-neutral title-ready hooks as desktop. */
  smw_game_runtime_machine_ready();

#if defined(SNESRECOMP_NET_ROLLBACK)
  /* RtlGameInfo already carries SMW's state_save_extra, state_load_extra,
   * snapshot_guard_identity and snapshot_preflight hooks. This callback adds
   * the missing complete raster tick to the framework's rollback resimulator. */
  snes_netplay_rb_set_replay_frame(smw_ios_rollback_frame);
  ctx->rollback_callback_bound = 1;
#endif

  return 0;
}

static void smw_ios_raster_pass(uint32_t frame) {
  /* This pass mutates deterministic guest state and must run for both live
   * simulation and rollback resimulation. Keep presentation/recorder/stream
   * hooks out of the rollback path unless their state is snapshotted too. */
  smw_game_runtime_begin_sim_frame(frame);
  if (g_rtl_game_info && g_rtl_game_info->draw_ppu_frame)
    g_rtl_game_info->draw_ppu_frame();
}

static uint16_t smw_ios_position_word(const CoopGuestPlayer *player, uint16_t address) {
  uint8_t lo = 0, hi = 0;
  (void)coop_guest_peek(player, address, &lo);
  (void)coop_guest_peek(player, (uint16_t)(address + 1u), &hi);
  return (uint16_t)(lo | ((uint16_t)hi << 8));
}

static void smw_ios_time_trial_positions(int32_t *x1, int32_t *y1,
                                         int32_t *x2, int32_t *y2) {
  *x1 = (int32_t)(uint16_t)(g_ram[0xd1] | ((uint16_t)g_ram[0xd2] << 8));
  *y1 = (int32_t)(uint16_t)(g_ram[0xd3] | ((uint16_t)g_ram[0xd4] << 8));
  *x2 = *y2 = 0;
  CoopMachine *machine = SmwCoopMachine();
  if (!machine) return;
  for (size_t i = 0; i < machine->actor_count; ++i) {
    const CoopActor *actor = &machine->actors[i];
    int32_t x = smw_ios_position_word(&actor->guest, 0x00d1);
    int32_t y = smw_ios_position_word(&actor->guest, 0x00d3);
    if (actor->input_seat == 0) { *x1 = x; *y1 = y; }
    else if (actor->input_seat == 1) { *x2 = x; *y2 = y; }
  }
}

static void smw_ios_complete_raster_frame(uint32_t frame,
    uint16_t player1, uint16_t player2) {
  smw_ios_raster_pass(frame);
  int32_t x1, y1, x2, y2;
  smw_ios_time_trial_positions(&x1, &y1, &x2, &y2);
  SmwTimeTrialReplayRecordFrame(player1, player2, x1, y1, x2, y2);
  smw_game_runtime_end_sim_frame(NULL, frame);
  smw_game_runtime_after_frame();
}

void smw_ios_game_set_touch_input(unsigned player, uint16_t buttons) {
  if (player < 2) g_smw_ios_touch_input[player] = buttons & 0x0fffu;
}

void smw_ios_game_set_controller_input(unsigned player, uint16_t buttons) {
  if (player < 2) g_smw_ios_controller_input[player] = buttons & 0x0fffu;
}

void smw_ios_game_set_time_trial_enabled(int enabled) {
  SmwTimeTrialSetEnabled(enabled != 0);
}

int smw_ios_game_time_trial_status(uint32_t *elapsed_frames,
    uint32_t *best_frames, int *running, int *finished) {
  if (elapsed_frames) *elapsed_frames = SmwTimeTrialElapsedFrames();
  if (best_frames) *best_frames = SmwTimeTrialBestFrames();
  if (running) *running = SmwTimeTrialRunning() ? 1 : 0;
  if (finished) *finished = SmwTimeTrialFinished() ? 1 : 0;
  return SmwTimeTrialEnabled() ? 1 : 0;
}

int smw_ios_game_time_trial_replay_available(void) {
  return SmwTimeTrialReplayAvailable(g_ram[0x13bf], SmwCoopPlayerCount() > 1 ? 2u : 1u) ? 1 : 0;
}

int smw_ios_game_time_trial_replay_start(void) {
  return SmwTimeTrialReplayStart(g_ram[0x13bf], SmwCoopPlayerCount() > 1 ? 2u : 1u) ? 1 : 0;
}

int smw_ios_game_time_trial_replay_playing(void) {
  return SmwTimeTrialReplayPlaying() ? 1 : 0;
}

int smw_ios_game_time_trial_staff_ghost_arm(void) {
  return SmwTimeTrialStaffGhostArm() ? 1 : 0;
}

int smw_ios_game_time_trial_staff_ghost_available(void) {
  return SmwTimeTrialStaffGhostAvailable(g_ram[0x13bf],
      SmwCoopPlayerCount() > 1 ? 2u : 1u) ? 1 : 0;
}

void smw_ios_game_time_trial_select_staff_ghost(int selected) {
  g_smw_ios_staff_ghost_selected = selected != 0;
}

int smw_ios_game_time_trial_ghost_delta(int32_t *dx1, int32_t *dy1,
    int32_t *dx2, int32_t *dy2) {
  int32_t live_x1, live_y1, live_x2, live_y2;
  int32_t ghost_x1, ghost_y1, ghost_x2, ghost_y2;
  smw_ios_time_trial_positions(&live_x1, &live_y1, &live_x2, &live_y2);
  if (!SmwTimeTrialGhostPosition(SmwTimeTrialElapsedFrames(),
          &ghost_x1, &ghost_y1, &ghost_x2, &ghost_y2)) return 0;
  if (dx1) *dx1 = ghost_x1 - live_x1;
  if (dy1) *dy1 = ghost_y1 - live_y1;
  if (dx2) *dx2 = ghost_x2 - live_x2;
  if (dy2) *dy2 = ghost_y2 - live_y2;
  return 1;
}

static int smw_ios_run_frame(void *opaque, uint32_t player1, uint32_t player2) {
  player1 |= g_smw_ios_touch_input[0] | g_smw_ios_controller_input[0];
  player2 |= g_smw_ios_touch_input[1] | g_smw_ios_controller_input[1];
#if defined(SNESRECOMP_NET)
  /* A local best time must not be committed from a speculative online frame. */
  if (snes_netplay_active() && SmwTimeTrialEnabled())
    SmwTimeTrialSetEnabled(false);
#endif
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->started || !ctx->machine)
    return SNES_IOS_FRAME_ERROR;

  uint32_t frame = ctx->simulation_tick;
#if defined(SNESRECOMP_NET)
  if (snes_netplay_active()) {
    /* Each peer contributes the locally assigned virtual controller. The
     * netplay session owns the authoritative tick; a rejected admission does
     * not execute the guest or consume a simulation frame. */
    int local_player = snes_netplay_input_player();
    uint32_t local_word = local_player == 1 ? player2 : player1;
    snes_netplay_stage_local((uint16_t)(local_word & 0x0fffu));
    if (!snes_netplay_poll_admit())
      return SNES_IOS_FRAME_STALLED;

    frame = snes_netplay_sim_tick();
    uint32_t network_word = snes_netplay_published_inputs() |
        snes_netplay_active_mask();
    if (!snesrecomp_host_engine_run_frame(network_word))
      return SNES_IOS_FRAME_ERROR; /* an admitted network tick may not be dropped */

    smw_ios_complete_raster_frame(frame, (uint16_t)player1, (uint16_t)player2);
    snes_netplay_finish_frame();
    ctx->simulation_tick = frame + 1u;
    return SNES_IOS_FRAME_ADVANCED;
  }
#endif

  uint16_t replay_player1 = 0, replay_player2 = 0;
  /* Consume sample zero on the level-entry transition frame too. Waiting
   * until game mode 0x14 would run one live-input frame and shift playback. */
  if (SmwTimeTrialReplayNext(g_ram[0x13bf],
          SmwCoopPlayerCount() > 1 ? 2u : 1u, &replay_player1, &replay_player2)) {
    player1 = replay_player1;
    player2 = replay_player2;
  }

  uint32_t word = SnesInputPackSeat((uint16_t)(player1 & SNES_INPUT_SEAT_MASK), 0) |
      SnesInputPackSeat((uint16_t)(player2 & SNES_INPUT_SEAT_MASK), 1) |
      (3u << 30);
  if (!snesrecomp_host_engine_run_frame(word))
    return SNES_IOS_FRAME_STALLED;
  smw_ios_complete_raster_frame(frame, (uint16_t)player1, (uint16_t)player2);
  ctx->simulation_tick = frame + 1u;
  return SNES_IOS_FRAME_ADVANCED;
}

static void smw_ios_present(void *opaque) {
#if SMW_IOS_HAS_METAL_PRESENTER
  (void)opaque;
  if (g_ppu && g_ppu->renderBuffer) {
    int32_t gx1 = 0, gy1 = 0, gx2 = 0, gy2 = 0;
    int ghost_count = 0;
    int using_staff_ghost = 0;
    int have_selected_ghost = 0;
    if (SmwTimeTrialEnabled() && g_ram[0x100] == 0x14) {
      if (g_smw_ios_staff_ghost_selected) {
        using_staff_ghost = SmwTimeTrialStaffGhostPosition(g_ram[0x13bf],
            SmwCoopPlayerCount() > 1 ? 2u : 1u,
            SmwTimeTrialElapsedFrames(), &gx1, &gy1, &gx2, &gy2) ? 1 : 0;
        have_selected_ghost = using_staff_ghost;
      } else {
        have_selected_ghost = SmwTimeTrialGhostPosition(SmwTimeTrialElapsedFrames(),
            &gx1, &gy1, &gx2, &gy2) ? 1 : 0;
      }
    }
    if (have_selected_ghost) {
      int camera_x = (int)(uint16_t)(g_ram[0x1a] | ((uint16_t)g_ram[0x1b] << 8));
      int camera_y = (int)(uint16_t)(g_ram[0x1c] | ((uint16_t)g_ram[0x1d] << 8));
      ghost_count = SmwCoopPlayerCount() > 1 ? 2 : 1;
      /* The recorded player coordinate is the feet-center anchor. */
      smw_ios_metal_renderer_set_staff_ghost_style(using_staff_ghost);
      smw_ios_metal_renderer_set_ghosts(gx1 - camera_x - 8,
          gy1 - camera_y - 28, gx2 - camera_x - 8, gy2 - camera_y - 28,
          ghost_count);
    } else {
      smw_ios_metal_renderer_set_staff_ghost_style(0);
      smw_ios_metal_renderer_set_ghosts(0, 0, 0, 0, 0);
    }
    smw_ios_metal_renderer_present(g_ppu->renderBuffer, 256, 224, g_ppu->renderPitch);
  }
#else
  (void)opaque;
#endif
}

static void smw_ios_stop(void *opaque) {
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->started)
    return;
#if defined(SNESRECOMP_NET_ROLLBACK)
  snes_netplay_rb_set_replay_frame(NULL);
  ctx->rollback_callback_bound = 0;
#endif
  smw_game_runtime_shutdown();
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
    .present = smw_ios_present,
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
      SmwCoopActive() && SmwCoopPlayerCount() == 2;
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
