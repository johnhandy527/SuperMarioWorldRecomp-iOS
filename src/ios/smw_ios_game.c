#include "smw_ios_game.h"

#include <limits.h>
#include <stdio.h>
#include <string.h>

#include "smw_game_runtime.h"
#include "smw_rtl.h"
#include "common_cpu_infra.h"
#include "common_rtl.h"
#include "desktop/host_engine.h"
#include "mods/coop/coop_runtime.h"
#include "mods/coop/coop_storage.h"
#include "runner_input.h"
#include "snes_netplay.h"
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

#if defined(SNESRECOMP_NET_ROLLBACK)
#include "netplay/snes_netplay_rb.h"
#endif


extern const RtlGameInfo kSmwGameInfo;
extern void SmwRendererInstallHooks(void);
/* Defined by src/mods/smw_coop_plugin.c. The UIKit host has no launcher Mods
 * view, so it registers the co-op activation callbacks here instead of through
 * the plugin constructor macro. */
extern int smw_coop_plugin_register(void);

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

#ifdef SMW_COOP_BUILD
#define SMW_IOS_DISPLAY_NAME "Super Mario World Co-op"
#else
#define SMW_IOS_DISPLAY_NAME "Super Mario World"
#endif

#if defined(SNESRECOMP_NET_ROLLBACK)
static void smw_ios_raster_pass(uint32_t frame);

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
  if (smw_coop_plugin_register() != 0)
    fprintf(stderr, "[SMW iOS] co-op plugin registration failed\n");
  /* A framework setup-host build (no ROM-generated funcs.h or dispatch table)
   * cannot run guest code. Refuse to claim a boot instead of presenting a
   * frozen screen. A real build never defines SNESRECOMP_SETUP_HOST. */
#if defined(SNESRECOMP_SETUP_HOST)
  fprintf(stderr, "[SMW iOS] this build has no recompiled SMW code; "
                  "generate it from a ROM before playing\n");
  return -1;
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

/* One completed simulation tick: the deterministic raster pass, then the
 * per-player frame end hooks. player1/player2 are the twelve-bit pad state the
 * guest just consumed, so netplay post-frame sync sees the same inputs the
 * live and rollback paths ran with. */
static void smw_ios_complete_raster_frame(uint32_t frame, uint16_t player1,
                                          uint16_t player2) {
  smw_ios_raster_pass(frame);
  smw_game_runtime_end_sim_frame(NULL, frame, player1, player2);
  smw_game_runtime_after_frame();
}

void smw_ios_game_set_touch_input(unsigned player, uint16_t buttons) {
  if (player < 2) g_smw_ios_touch_input[player] = buttons & 0x0fffu;
}

void smw_ios_game_set_controller_input(unsigned player, uint16_t buttons) {
  if (player < 2) g_smw_ios_controller_input[player] = buttons & 0x0fffu;
}

static int smw_ios_run_frame(void *opaque, uint32_t player1, uint32_t player2) {
  player1 |= g_smw_ios_touch_input[0] | g_smw_ios_controller_input[0];
  player2 |= g_smw_ios_touch_input[1] | g_smw_ios_controller_input[1];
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
    if (!snes_netplay_poll_admit()) {
      /* Not admitted: the guest does not run and no simulation frame is
       * consumed. Present the last completed frame and service the network. */
      return SNES_IOS_FRAME_STALLED;
    }

    frame = snes_netplay_sim_tick();
    uint32_t network_word = snes_netplay_published_inputs() |
        snes_netplay_active_mask();
    if (!SmwRunHostFrame(network_word))
      return SNES_IOS_FRAME_ERROR; /* an admitted network tick may not be dropped */

    smw_ios_complete_raster_frame(frame, (uint16_t)(player1 & 0x0fffu),
                                  (uint16_t)(player2 & 0x0fffu));
    snes_netplay_finish_frame();
    ctx->simulation_tick = frame + 1u;
    return SNES_IOS_FRAME_ADVANCED;
  }
#endif

  uint32_t word = SnesInputPackSeat((uint16_t)(player1 & SNES_INPUT_SEAT_MASK), 0) |
      SnesInputPackSeat((uint16_t)(player2 & SNES_INPUT_SEAT_MASK), 1) |
      (3u << 30);
  if (!SmwRunHostFrame(word))
    return SNES_IOS_FRAME_STALLED;
  smw_ios_complete_raster_frame(frame, (uint16_t)(player1 & 0x0fffu),
                                (uint16_t)(player2 & 0x0fffu));
  ctx->simulation_tick = frame + 1u;
  return SNES_IOS_FRAME_ADVANCED;
}

static void smw_ios_present(void *opaque) {
#if SMW_IOS_HAS_METAL_PRESENTER
  (void)opaque;
  SMWMetalRendererPresent(g_smw_ios_pixels, 256, 224, 256 * 4);
#else
  (void)opaque;
#endif
}

int smw_ios_game_is_running(void) { return g_smw_ios_context.started; }

/* The framework never enters guest code without a local ROM. An unplayable
 * setup-host build reports that clearly instead of pretending to boot. */
const char *smw_ios_game_ui_pretty_name(void) { return SMW_IOS_DISPLAY_NAME; }

static const SnesIOSHostGame g_smw_ios_game = {
    .title = SMW_IOS_DISPLAY_NAME,
    .start = smw_ios_start,
    .run_frame = smw_ios_run_frame,
    .present = smw_ios_present,
    .save_requested = NULL,
};

int smw_ios_game_activate(const uint8_t *rom, size_t rom_size,
                          const char *rom_path,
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

int smw_ios_game_start_direct_ip_netplay(int is_host, const char *peer_host,
                                               uint16_t tcp_port) {
#if defined(SNESRECOMP_NET)
  SnesNetplayConfig config;
  unsigned udp_port = (unsigned)tcp_port + 1u;
  if (!g_smw_ios_context.started || !g_smw_ios_context.rollback_callback_bound ||
      tcp_port == 0 || udp_port > 65535u || (!is_host && (!peer_host || !peer_host[0])))
    return -1;
  if (snes_netplay_active())
    return 0;

  snes_netplay_config_defaults(&config);
  config.enabled = 1;
  config.local_slot = is_host ? 0 : 1;
  config.slot_count = 2;
  config.input_player = 0;
  config.input_delay = 2;
  config.rollback = 1;
  config.transport = 2; /* Force the framework's direct LAN UDP transport. */
  config.session_id = 1;
  if (is_host) {
    /* Host learns the guest's UDP endpoint from the first valid RNet packet. */
    snprintf(config.bind_hostport, sizeof(config.bind_hostport), "0.0.0.0:%u", udp_port);
    config.peer_hostport[0] = '\0';
  } else {
    /* Guest binds an ephemeral local UDP port and dials the host's paired UDP port. */
    snprintf(config.bind_hostport, sizeof(config.bind_hostport), ":0");
    if (snprintf(config.peer_hostport, sizeof(config.peer_hostport), "%s:%u",
                 peer_host, udp_port) >= (int)sizeof(config.peer_hostport))
      return -1;
  }
  return snes_netplay_start(&config);
#else
  (void)is_host; (void)peer_host; (void)tcp_port;
  return -1;
#endif
}

void smw_ios_game_stop_direct_ip_netplay(void) {
#if defined(SNESRECOMP_NET)
  if (snes_netplay_active()) snes_netplay_shutdown();
#endif
}

int smw_ios_game_netplay_connected(void) {
#if defined(SNESRECOMP_NET)
  return snes_netplay_active() && snes_netplay_is_running();
#else
  return 0;
#endif
}

int smw_ios_game_netplay_rollback_active(void) {
#if defined(SNESRECOMP_NET_ROLLBACK)
  return snes_netplay_rollback_active();
#else
  return 0;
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

const SnesIOSHostGame *snesrecomp_ios_game(void) {
  if (!g_smw_ios_context.rom || !g_smw_ios_context.rom_size ||
      !g_smw_ios_context.rom_path[0])
    return NULL;
  return &g_smw_ios_game;
}
