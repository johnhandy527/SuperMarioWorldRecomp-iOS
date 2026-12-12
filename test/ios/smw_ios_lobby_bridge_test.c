#include "smw_ios_lobby_bridge.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

#include "snes_lobby_client.h"
#include "snes_netplay.h"

static int configured, connected, server_ready, in_room, host, ready, all_ready, launch_pending;
static const char *last_disc_fp;
static SnesLobbyModOfferFn installed_mod_offer;
static int game_ready = 1, net_active, net_running, peer_lost, return_requested;
static int request_lists, set_ready_calls, clear_launch_calls, leave_calls;
static int lobby_pump_calls, lobby_disconnect_calls;
static int connect_calls, create_calls, join_calls, start_calls, shutdown_calls;
static int net_start_result, net_start_calls, connect_wait_resets;
static const char *last_url, *last_name, *last_game, *last_version, *last_host_bind;
static const char *last_guest_bind, *last_room_name, *last_password;
static int last_max_slots, last_ready_value;
static SnesLobbyMatchCaps current_caps;
static SnesLobbyMatchCaps created_caps;
static SnesLobbyMatchCaps start_caps;
static SnesLobbyRow rows[3];
static int row_count;
static SnesLobbyJoinInfo launch_info;
static SnesNetplayConfig started_cfg;
static uint32_t sim_tick = 123;

void snes_lobby_configure(void) { configured++; }
void snes_lobby_set_game_identity(const char *game, const char *version) {
    last_game = game; last_version = version;
}
void snes_lobby_set_display_name(const char *name) { last_name = name; }
void rnet_lobby_set_disc_fp(const char *fp) { last_disc_fp = fp; }
void rnet_lobby_set_mod_offer_supplier(SnesLobbyModOfferFn fn, void *ctx) {
    (void)ctx; installed_mod_offer = fn;
}
void rnet_lobby_set_mod_transfer_hooks(SnesLobbyModExportFn export_fn,
                                       SnesLobbyModFreeFn free_fn,
                                       SnesLobbyModInstallFn install_fn,
                                       void *ctx) {
    (void)export_fn; (void)free_fn; (void)install_fn; (void)ctx;
}
int snes_lobby_connect(const char *url) { connect_calls++; last_url = url; return 0; }
int snes_lobby_create(const char *name, const char *game, const char *version,
                      const char *password, const char *bind,
                      const SnesLobbyMatchCaps *caps, int max_slots) {
    create_calls++; last_room_name = name; last_game = game; last_version = version;
    last_password = password; last_host_bind = bind; last_max_slots = max_slots;
    if (caps) created_caps = *caps;
    return 0;
}
int snes_lobby_join(const char *id, const char *password, const char *bind) {
    join_calls++; last_room_name = id; last_password = password; last_guest_bind = bind;
    return 0;
}
const SnesLobbyMatchCaps *snes_lobby_match_caps(void) { return &current_caps; }
int snes_lobby_request_start(const SnesLobbyMatchCaps *caps) {
    if (caps) start_caps = *caps;
    return 0;
}

int rnet_lobby_connected(void) { return connected; }
int rnet_lobby_ready(void) { return server_ready; }
void rnet_lobby_disconnect(void) { lobby_disconnect_calls++; connected = 0; }
void rnet_lobby_pump(void) { lobby_pump_calls++; }
void rnet_lobby_request_list(void) { request_lists++; }
int rnet_lobby_list_count(void) { return row_count; }
int rnet_lobby_list_get(int i, SnesLobbyRow *out) {
    if (i < 0 || i >= row_count || !out) return 0;
    *out = rows[i]; return 1;
}
int rnet_lobby_in_lobby(void) { return in_room; }
int rnet_lobby_is_host(void) { return host; }
int rnet_lobby_local_ready(void) { return ready; }
int rnet_lobby_all_ready(void) { return all_ready; }
int rnet_lobby_member_count(void) { return in_room ? 2 : 0; }
int rnet_lobby_set_ready(int value) {
    set_ready_calls++; last_ready_value = value; ready = value; return 0;
}
int rnet_lobby_local_wire_slot(void) { return -1; }
int rnet_lobby_launch_pending(void) { return launch_pending; }
int rnet_lobby_try_fill_launch(SnesLobbyJoinInfo *out) {
    if (!launch_pending || !out) return 0;
    *out = launch_info; return 1;
}
void rnet_lobby_clear_launch_pending(void) { clear_launch_calls++; launch_pending = 0; }
int rnet_lobby_leave(void) { leave_calls++; in_room = 0; return 0; }

void snes_netplay_config_defaults(SnesNetplayConfig *cfg) {
    memset(cfg, 0, sizeof(*cfg)); cfg->rollback = 1; cfg->input_delay = 2;
    cfg->input_player = -1; cfg->session_id = 1;
}
void snes_netplay_apply_env(SnesNetplayConfig *cfg) { (void)cfg; }
void snes_netplay_connect_wait_reset(void) { connect_wait_resets++; }
int snes_netplay_start(const SnesNetplayConfig *cfg) {
    net_start_calls++; started_cfg = *cfg;
    if (net_start_result == 0) net_active = 1;
    return net_start_result;
}
int snes_netplay_active(void) { return net_active; }
int snes_netplay_is_running(void) { return net_running; }
int snes_netplay_peer_disconnected(uint32_t timeout) { (void)timeout; return peer_lost; }
int snes_netplay_return_to_lobby_requested(void) { return return_requested; }
const char *snes_netplay_refusal(void) { return "boot_digest_mismatch"; }
void snes_netplay_shutdown(void) { shutdown_calls++; net_active = 0; net_running = 0; }
void snes_netplay_clear_return_to_lobby(void) { return_requested = 0; }
int snes_netplay_rollback_active(void) { return net_active && started_cfg.rollback; }
uint32_t snes_netplay_sim_tick(void) { return sim_tick; }
int smw_ios_game_netplay_ready(void) { return game_ready; }

static void reset(void) {
    configured = connected = server_ready = in_room = host = ready = all_ready = launch_pending = 0;
    game_ready = 1; net_active = net_running = peer_lost = return_requested = 0;
    request_lists = set_ready_calls = clear_launch_calls = leave_calls = 0;
    lobby_pump_calls = lobby_disconnect_calls = 0;
    connect_calls = create_calls = join_calls = start_calls = shutdown_calls = 0;
    net_start_result = net_start_calls = connect_wait_resets = 0;
    last_url = last_name = last_game = last_version = last_host_bind = NULL;
    last_disc_fp = NULL; installed_mod_offer = NULL;
    last_guest_bind = last_room_name = last_password = NULL;
    last_max_slots = last_ready_value = row_count = 0;
    memset(&current_caps, 0, sizeof(current_caps));
    memset(&created_caps, 0, sizeof(created_caps));
    memset(&start_caps, 0, sizeof(start_caps));
    memset(rows, 0, sizeof(rows));
    memset(&launch_info, 0, sizeof(launch_info));
    memset(&started_cfg, 0, sizeof(started_cfg));
}

static void test_connect_and_room_filter(void) {
    SmwIOSLobbyRoom room;
    reset();
    assert(smw_ios_lobby_connect(NULL, "Player One") == 0);
    assert(configured == 1 && connect_calls == 1 && last_url == NULL);
    assert(strcmp(last_name, "Player One") == 0);
    assert(strcmp(last_game, "Super Mario World") == 0);
    assert(last_version && last_version[0]);
    smw_ios_lobby_pump();
    assert(lobby_pump_calls == 1); /* Pump while connecting, before connected(). */
    assert(last_disc_fp && last_disc_fp[0]);
    assert(installed_mod_offer != NULL);
    assert(installed_mod_offer(NULL, 0, NULL) == 0);
    connected = 1; server_ready = 1;
    snprintf(rows[0].lobby_id, sizeof(rows[0].lobby_id), "smw-room");
    snprintf(rows[0].name, sizeof(rows[0].name), "SMW Room");
    snprintf(rows[0].game_name, sizeof(rows[0].game_name), "Super Mario World");
    snprintf(rows[0].game_version, sizeof(rows[0].game_version), "%s", last_version);
    rows[0].player_count = 1; rows[0].max_slots = 2;
    snprintf(rows[1].game_name, sizeof(rows[1].game_name), "Other Game");
    snprintf(rows[1].game_version, sizeof(rows[1].game_version), "%s", last_version);
    snprintf(rows[2].game_name, sizeof(rows[2].game_name), "Super Mario World");
    snprintf(rows[2].game_version, sizeof(rows[2].game_version), "different");
    row_count = 3;
    server_ready = 0;
    assert(smw_ios_lobby_refresh() == -1 && request_lists == 0);
    server_ready = 1;
    assert(smw_ios_lobby_refresh() == 0 && request_lists == 1);
    assert(smw_ios_lobby_room_count() == 1);
    assert(smw_ios_lobby_room_get(0, &room));
    assert(strcmp(room.lobby_id, "smw-room") == 0);
    assert(room.player_count == 1 && room.max_slots == 2);
}

static void test_host_join_ready_and_start(void) {
    reset(); connected = server_ready = 1;
    assert(smw_ios_lobby_host("Friday Co-op", "secret") == 0);
    assert(create_calls == 1 && last_max_slots == 2);
    assert(strcmp(last_room_name, "Friday Co-op") == 0);
    assert(strcmp(last_password, "secret") == 0);
    assert(strcmp(last_host_bind, "0.0.0.0:7777") == 0);
    assert(created_caps.valid && created_caps.rollback == 1);
    assert(created_caps.input_delay == 2 && created_caps.input_prediction == 6);
    assert(smw_ios_lobby_join("lobby-id", "pw") == 0);
    assert(join_calls == 1 && strcmp(last_room_name, "lobby-id") == 0);
    assert(strcmp(last_guest_bind, "0.0.0.0:7778") == 0);
    assert(smw_ios_lobby_set_ready(1) == -1); /* not seated yet */
    in_room = 1; host = 1; all_ready = 1;
    current_caps.valid = 1; current_caps.rollback = 0;
    assert(smw_ios_lobby_start() == -1);
    current_caps.rollback = 1;
    game_ready = 0;
    assert(smw_ios_lobby_set_ready(1) == -1);
    assert(smw_ios_lobby_start() == -1);
    game_ready = 1;
    all_ready = 0;
    assert(smw_ios_lobby_start() == -1); /* both seats are not ready */
    all_ready = 1;
    host = 0;
    assert(smw_ios_lobby_start() == -1); /* guests cannot issue host start */
    host = 1;
    assert(smw_ios_lobby_set_ready(1) == 0 && last_ready_value == 1);
    assert(smw_ios_lobby_start() == 0);
    assert(start_caps.valid && start_caps.rollback == 1);
}

static void test_launch_maps_ice_and_rollback_settings(void) {
    SmwIOSLobbySnapshot snapshot;
    reset(); connected = server_ready = in_room = 1; host = 0; launch_pending = 1;
    memset(&current_caps, 0, sizeof(current_caps));
    current_caps.valid = 1; current_caps.input_delay = 3;
    current_caps.rollback = 1; current_caps.input_prediction = 9;
    current_caps.force_turn = 1;
    launch_info.ok = 1; launch_info.local_slot = 1; launch_info.player_count = 2;
    launch_info.session_id = 77; launch_info.transport_host = 1;
    launch_info.transport_ice_hub = 1;
    snprintf(launch_info.bind_hostport, sizeof(launch_info.bind_hostport), "0.0.0.0:0");
    launch_info.peer_hostport[0] = '\0';
    assert(smw_ios_lobby_consume_launch() == 1);
    assert(net_start_calls == 1 && connect_wait_resets == 1);
    assert(started_cfg.enabled && started_cfg.local_slot == 1 && started_cfg.slot_count == 2);
    assert(started_cfg.session_id == 77 && started_cfg.rollback == 1);
    assert(started_cfg.input_delay == 3 && started_cfg.input_prediction == 9);
    assert(started_cfg.force_turn == 1 && started_cfg.transport_ice_hub == 1);
    assert(started_cfg.transport_host == 1);
    assert(clear_launch_calls == 1 && !launch_pending);
    net_running = 1; peer_lost = 1;
    smw_ios_lobby_pump();
    assert(shutdown_calls == 1 && !net_active && last_ready_value == 0);
    assert(smw_ios_lobby_snapshot(&snapshot) == 0);
    assert(!snapshot.netplay_active && snapshot.connected && snapshot.server_ready && snapshot.in_lobby);
    assert(strstr(snapshot.error, "disconnected") != NULL);
    smw_ios_lobby_disconnect();
    assert(lobby_disconnect_calls == 1);
}

static void test_leave_stops_netplay_and_clears_readiness(void) {
    reset(); connected = in_room = ready = net_active = net_running = 1;
    assert(smw_ios_lobby_leave() == 0);
    assert(shutdown_calls == 1 && !net_active && !net_running);
    assert(set_ready_calls == 1 && last_ready_value == 0);
    assert(leave_calls == 1 && !in_room);
}

static void test_launch_failure_and_refusal_return_to_room(void) {
    reset(); connected = in_room = 1; launch_pending = 1;
    launch_info.local_slot = 0; launch_info.player_count = 2; launch_info.session_id = 5;
    current_caps.valid = 1; current_caps.rollback = 1;
    current_caps.input_delay = 2; current_caps.input_prediction = 6;
    net_start_result = -4;
    assert(smw_ios_lobby_consume_launch() == -1);
    assert(clear_launch_calls == 1 && last_ready_value == 0);
    assert(strstr(smw_ios_lobby_last_error(), "error -4") != NULL);

    reset(); connected = in_room = 1; launch_pending = 1;
    launch_info.local_slot = 0; launch_info.player_count = 2; launch_info.session_id = 6;
    current_caps.valid = 1; current_caps.rollback = 0;
    assert(smw_ios_lobby_consume_launch() == -1);
    assert(net_start_calls == 0 && clear_launch_calls == 1 && last_ready_value == 0);
    assert(strstr(smw_ios_lobby_last_error(), "rollback") != NULL);

    reset(); connected = in_room = 1; net_active = 1; return_requested = 1;
    smw_ios_lobby_pump();
    assert(shutdown_calls == 1 && !net_active && !return_requested);
    assert(last_ready_value == 0);
    assert(strstr(smw_ios_lobby_last_error(), "boot_digest_mismatch") != NULL);
}

int main(void) {
    test_connect_and_room_filter();
    test_host_join_ready_and_start();
    test_launch_maps_ice_and_rollback_settings();
    test_leave_stops_netplay_and_clears_readiness();
    test_launch_failure_and_refusal_return_to_room();
    puts("SMW iOS lobby bridge: ok");
    return 0;
}
