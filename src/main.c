/* Mario World identity and composition; the engine owns the desktop host. */
#include "desktop/host_main.h"
#include "desktop/config.h"
#include "host_paths.h"
#include "recomp_launcher.h"
#include "snesrecomp_rom_identity.h"
#include "common_cpu_infra.h"
#include "common_rtl.h"
#include "snes/ppu.h"
#include "snes/snes.h"
#include "smw_renderer.h"
#include "smw_replay.h"
#include "smw_spc_player.h"
#include "mods/coop/coop_runtime.h"
#include "mods/coop/coop_storage.h"
#include "mods/falcon/smw_falcon_presentation_runtime.h"
#include "mod_runtime.h"
#include "foreign_controller.h"
#include "post_mortem.h"
#include "smw_game_runtime.h"
#include <stdio.h>
#include <string.h>
#ifdef SMW_COOP_BUILD
#include "coop_patch.h"
static int prepare_rom(uint8_t **rom,size_t *size,const char *path) {
  char patch[2048];(void)path;
  if(!snesrecomp_install_dir_path("assets/patches/smw_coop.ips",patch,sizeof(patch)))return 0;
  return CoopApplyPatch(rom,size,patch);
}
#endif
#if defined(SNES_HAS_LOBBY_CLIENT)
#include "netplay/snes_host_lobby.h"
static const SnesHostLobbyOpts *lobby_options(void) {
  static const SnesHostLobbyOpts options={.auto_ready_guests=1,.rematch_set_ready=1,.max_players=2};
  return &options;
}
#endif
#if SNESRECOMP_ENABLE_LUA
#include "lua_fire_stream.h"
#include "lua_bridge.h"
#endif
extern const RtlGameInfo kSmwGameInfo;
extern const SnesReplaySessionGame kSmwReplaySession;
extern void SmwRendererInstallHooks(void);
static char legacy_msu1_dir[2048];
static bool legacy_msu1_enabled;
static void migrate_music(void) {
  if(!legacy_msu1_dir[0])return;
  const char *package="super-mario-world.enhancement.msu1";
  const RecompLauncherCModProvider *provider=snes_mod_runtime_launcher_provider_c();
  RecompLauncherCModResource resource={0};
  if(!provider || !provider->feature_resource_get || !provider->feature_resource_set_path ||
      !provider->feature_resource_get(provider->ctx,package,"msu1",0,&resource))return;
  if(!resource.path[0]) {
    char absolute[2048];
    if(!snesrecomp_abspath(legacy_msu1_dir,absolute,sizeof(absolute)) ||
        !provider->feature_resource_set_path(provider->ctx,package,"msu1","music_pack",absolute))return;
    if(legacy_msu1_enabled && provider->feature_enable)
      provider->feature_enable(provider->ctx,package,"msu1",1);
  }
  /* The resource persists with the next validated mod plan; remove the old
   * configuration keys so a later explicit player choice cannot be reseeded. */
  if(!snes_mod_runtime_save_preferences_c())return;
  legacy_msu1_dir[0]=0;ConfigSetBindings(NULL,0);g_config_dirty=true;
}
static struct SpcPlayer *create_spc(void) {
  /* The shared host has created its APU mutex before this callback. */
  smw_falcon_presentation_audio_ready();
  return SmwSpcPlayer_Create();
}
static void rom_loaded(const uint8_t *rom,size_t size) { smw_game_runtime_rom_loaded(rom,size); }
static void ready(void) { smw_game_runtime_machine_ready(); }
static void reset(void) { smw_game_runtime_reset(); }
static void stop(void) { smw_game_runtime_shutdown(); }
static void prepare(int dw,int dh,int *w,int *h) {
  g_smw_viewport=SmwCalculateViewport(&g_smw_video,dw,dh,
      SnesDisplayAspect_Clamp(g_config.display_aspect));
  SmwReplayViewport(&g_smw_viewport);
  *w=g_smw_viewport.width; *h=224;
}
static void begin_raster(unsigned frame) { smw_game_runtime_begin_sim_frame(frame); }
static void end_raster(const uint8_t *pixels,unsigned frame) { smw_game_runtime_end_sim_frame(pixels,frame); }
static int draw(uint8_t *dst,size_t pitch,const uint8_t *stock,int w,int h,double alpha) {
  return smw_game_runtime_draw_frame(dst,pitch,stock,w,h,alpha);
}
static void after(const SnesDesktopHostFrameStats *stats) {
  (void)stats;
  smw_game_runtime_after_frame();
}
static int base_width(int width) { (void)width; return (int)(g_smw_viewport.aspect*224+0.5); }
static void viewport(int w,int h,int dw,int dh,SnesDisplayViewport *out) {
  (void)w; (void)h; *out=SnesDisplayAspect_FitViewport(g_smw_viewport.aspect,dw,dh);
}
int main(int argc,char **argv) {
  static const SnesConfigBinding legacy_music[]={
    {"Sound","Msu1Dir",SNES_CONFIG_STRING,legacy_msu1_dir,sizeof(legacy_msu1_dir)},
    {"Sound","Msu1Enabled",SNES_CONFIG_BOOL,&legacy_msu1_enabled},
  };
  ConfigSetBindings(legacy_music,2);
  static const char *const required_mods[]={"super-mario-world.gameplay.native-coop",NULL};
  const SnesDesktopHostGame game={
    .required_mod_packages=required_mods,
    .mods_initialized=migrate_music,.sram_read_allowed=smw_game_runtime_sram_read_allowed,.sram_write_allowed=smw_game_runtime_sram_write_allowed,
#ifdef SMW_COOP_BUILD
    .display_name="Super Mario World Co-op",.window_title="Super Mario World Co-op",
    .launcher_title="Super Mario World Co-op",
#else
    .display_name="Super Mario World",.window_title="Super Mario World",
    .launcher_title="Super Mario World",
#endif
    .region="USA",
    .rom_file=SNESRECOMP_ROM_FILE,.expected_sha256_hex=SNESRECOMP_ROM_EXPECTED_SHA256,
    .expected_crc32_hex=SNESRECOMP_ROM_EXPECTED_CRC32,.game_id=SNESRECOMP_ROM_GAME_ID,
    .build_version=SNESRECOMP_BUILD_VERSION,.game_info=&kSmwGameInfo,.num_players=2,
    .env_prefix="SMW",.debug_port=4377,
#ifdef SMW_COOP_BUILD
    .sram_path="saves/ips-coop/save.srm",
#else
    .sram_path="saves/save.srm",
#endif
    #ifdef SMW_COOP_BUILD
    .prepare_rom=prepare_rom,
#else

#endif
    .display_aspect_supported=1,.shader_supported=1,
    .state_menu_hotkeys=1,.rewind_settings=1,.in_game_launcher=1,
    .create_spc_player=create_spc,.replay_session=&kSmwReplaySession,
    .on_rom_loaded=rom_loaded,.on_machine_ready=ready,.on_reset=reset,.on_shutdown=stop,
    .prepare_frame=prepare,.begin_sim_frame=begin_raster,.end_sim_frame=end_raster,
    .draw_frame=draw,.window_base_width=base_width,.compute_viewport=viewport,
    .after_run_frame=after,
#if defined(SNES_HAS_LOBBY_CLIENT)
    .lobby_options=lobby_options,
#endif
  };
  return snesrecomp_desktop_main(&game,argc,argv);
}
