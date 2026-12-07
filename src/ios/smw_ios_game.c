#include "smw_ios_game.h"

#include <limits.h>
#include <stdio.h>
#include <string.h>

#include "smw_game_runtime.h"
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
#include "ios/Renderer/SMWMetalRenderer.h"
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
static uint16_t g_smw_ios_touch_input[2];
static uint16_t g_smw_ios_controller_input[2];
static int g_smw_ios_trace_udp_connected;
static uint8_t g_smw_ios_pixels[256u * 224u * 4u];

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
  if (g_rtl_game_info && g_rtl_game_info->draw_ppu_frame)
    g_rtl_game_info->draw_ppu_frame();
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

static void smw_ios_complete_raster_frame(void) {
  /* draw_ppu_frame is the guest raster pass: SMW's H/V IRQ and HDMA work must
   * run once per simulated frame even before the native surface is presented. */
  smw_game_runtime_begin_sim_frame(0);
  if (g_rtl_game_info && g_rtl_game_info->draw_ppu_frame)
    g_rtl_game_info->draw_ppu_frame();
  smw_game_runtime_end_sim_frame(NULL, 0);
  smw_game_runtime_after_frame();
}

void smw_ios_game_set_touch_input(unsigned player, uint16_t buttons) {
  if (player < 2) g_smw_ios_touch_input[player] = buttons & 0x0fffu;
#if defined(SNESRECOMP_NET_ROLLBACK)
  if (player < 2) snes_netplay_rb_trace_event("ios_touch_input", snes_netplay_sim_tick(), (int)player,
      buttons & 0x0fffu, 0, 0, 0, "UIKit touch control mask");
#endif
}

void smw_ios_game_set_controller_input(unsigned player, uint16_t buttons) {
  if (player < 2) g_smw_ios_controller_input[player] = buttons & 0x0fffu;
#if defined(SNESRECOMP_NET_ROLLBACK)
  if (player < 2) snes_netplay_rb_trace_event("ios_controller_input", snes_netplay_sim_tick(), (int)player,
      buttons & 0x0fffu, 0, 0, 0, "GameController button mask");
#endif
}

static int smw_ios_run_frame(void *opaque, uint32_t player1, uint32_t player2) {
  player1 |= g_smw_ios_touch_input[0] | g_smw_ios_controller_input[0];
  player2 |= g_smw_ios_touch_input[1] | g_smw_ios_controller_input[1];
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
#if defined(SNESRECOMP_NET_ROLLBACK)
    snes_netplay_rb_trace_event("input_local_sample", snes_netplay_sim_tick(),
        local_player, local_word & 0x0fffu, 0, 0, 0, "merged touch and controller input");
#endif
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

static void smw_ios_present(void *opaque) {
#if SMW_IOS_HAS_METAL_PRESENTER
  (void)opaque;
  if (g_ppu && g_ppu->renderBuffer)
    smw_ios_metal_renderer_present(g_ppu->renderBuffer, 256, 224, g_ppu->renderPitch);
#else
  (void)opaque;
#endif
}

static void smw_ios_stop(void *opaque) {
  SmwIOSGameContext *ctx = (SmwIOSGameContext *)opaque;
  if (!ctx || !ctx->started)
    return;
#if defined(SNESRECOMP_NET_ROLLBACK)
  smw_ios_game_stop_direct_ip_netplay();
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
  g_smw_ios_trace_udp_connected = 0;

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
  int start_result = snes_netplay_start(&config);
#if defined(SNESRECOMP_NET_ROLLBACK)
  if (start_result == 0)
    snes_netplay_rb_trace_event("session_start", snes_netplay_sim_tick(),
        config.local_slot, 0, 0, 0, 0,
        is_host ? "direct-IP host UDP session requested" : "direct-IP guest UDP session requested");
#endif
  return start_result;
#else
  (void)is_host; (void)peer_host; (void)tcp_port;
  return -1;
#endif
}

void smw_ios_game_stop_direct_ip_netplay(void) {
#if defined(SNESRECOMP_NET_ROLLBACK)
  /* The view controller may stop polling as soon as readiness is reported.
   * Preserve the terminal transport edge here so graceful teardown and app
   * shutdown cannot leave an exported trace looking continuously connected. */
  if (g_smw_ios_trace_udp_connected) {
    g_smw_ios_trace_udp_connected = 0;
    snes_netplay_rb_trace_event("udp_disconnected", snes_netplay_sim_tick(),
        snes_netplay_local_slot(), 0, 0, 0, 0, "UDP session stopped");
  }
#endif
#if defined(SNESRECOMP_NET)
  if (snes_netplay_active()) snes_netplay_shutdown();
#endif
#if defined(SNESRECOMP_NET_ROLLBACK)
  snes_netplay_rb_trace_event("session_stop", 0, -1, 0, 0, 0, 0,
                              "direct-IP session stopped");
  snes_netplay_rb_trace_close();
#endif
}

void smw_ios_game_configure_telemetry(const char *path, const char *role,
                                      const char *session_id) {
#if defined(SNESRECOMP_NET_ROLLBACK)
  snes_netplay_rb_trace_configure(path, role, session_id);
#else
  (void)path; (void)role; (void)session_id;
#endif
}

int smw_ios_game_netplay_connected(void) {
#if defined(SNESRECOMP_NET)
  int connected = snes_netplay_active() && snes_netplay_is_running();
#if defined(SNESRECOMP_NET_ROLLBACK)
  if (connected && !g_smw_ios_trace_udp_connected) {
    g_smw_ios_trace_udp_connected = 1;
    snes_netplay_rb_trace_event("udp_connected", snes_netplay_sim_tick(),
        snes_netplay_local_slot(), 0, 0, 0, 0,
        snes_netplay_rollback_active() ? "UDP connected; rollback active"
                                      : "UDP connected; delay-sync fallback");
  } else if (!connected && g_smw_ios_trace_udp_connected) {
    g_smw_ios_trace_udp_connected = 0;
    snes_netplay_rb_trace_event("udp_disconnected", snes_netplay_sim_tick(),
        snes_netplay_local_slot(), 0, 0, 0, 0, "UDP session no longer running");
  }
#endif
  return connected;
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
