#include "smw_ios_lobby_bridge.h"

#include <stdio.h>
#include <string.h>

#include "snes_lobby_client.h"
#include "snes_netplay.h"
#include "smw_ios_game.h"
#ifndef SNESRECOMP_ROM_EXPECTED_SHA256
#include "snesrecomp_rom_identity.h"
#endif

static char g_lobby_error[192];
static int g_lobby_configured;

/* The iPad target ships a fixed, built-in co-op runtime rather than a user
 * installable mod set. Announce that this build has no external mod packages
 * instead of omitting the offer and being rejected by rooms with a mod gate. */
static int smw_ios_empty_mod_offer(SnesLobbyModPkg *out, int max, void *ctx)
{
    (void)out;
    (void)max;
    (void)ctx;
    return 0;
}

static void lobby_error(const char *message)
{
    snprintf(g_lobby_error, sizeof(g_lobby_error), "%s", message ? message : "");
}

static void default_match_caps(SnesLobbyMatchCaps *caps)
{
    memset(caps, 0, sizeof(*caps));
    caps->valid = 1;
    caps->input_delay = 2;
    caps->rollback = 1;
    caps->input_prediction = 6;
    caps->widescreen_hud = 1;
}

int smw_ios_lobby_connect(const char *websocket_url, const char *display_name)
{
    snes_lobby_configure();
    g_lobby_configured = 1;
    snes_lobby_set_game_identity("Super Mario World", SNES_GAME_VERSION);
    snes_lobby_set_disc_fp(SNESRECOMP_ROM_EXPECTED_SHA256);
    snes_lobby_set_mod_offer_supplier(smw_ios_empty_mod_offer, NULL);
    snes_lobby_set_mod_transfer_hooks(NULL, NULL, NULL, NULL);
    snes_lobby_set_display_name(display_name && display_name[0]
                                    ? display_name : "iPad Player");
    lobby_error("");
    return snes_lobby_connect(websocket_url && websocket_url[0]
                                  ? websocket_url : NULL);
}

void smw_ios_lobby_pump(void)
{
    /* The lobby pump also completes the initial WebSocket handshake; it must
     * run while connecting, not only after connected() becomes true. */
    if (g_lobby_configured)
        snes_lobby_pump();

    if (!snes_netplay_active())
        return;

    if (snes_netplay_return_to_lobby_requested()) {
        const char *why = snes_netplay_refusal();
        lobby_error(why && why[0] ? why : "The rollback session was refused.");
        snes_netplay_shutdown();
        snes_netplay_clear_return_to_lobby();
        (void)snes_lobby_set_ready(0);
        return;
    }

    if (snes_netplay_is_running() && snes_netplay_peer_disconnected(3000u)) {
        lobby_error("The other player disconnected. The session stopped and the room is ready for another match.");
        snes_netplay_shutdown();
        (void)snes_lobby_set_ready(0);
    }
}

void smw_ios_lobby_disconnect(void)
{
    if (snes_netplay_active())
        snes_netplay_shutdown();
    if (g_lobby_configured) {
        if (snes_lobby_in_lobby())
            (void)snes_lobby_leave();
        snes_lobby_disconnect();
    }
}

int smw_ios_lobby_refresh(void)
{
    if (!rnet_lobby_ready()) {
        lobby_error("Wait for the online lobby server to finish connecting.");
        return -1;
    }
    snes_lobby_request_list();
    return 0;
}

int smw_ios_lobby_room_count(void)
{
    int i, count = 0;
    for (i = 0; i < snes_lobby_list_count(); ++i) {
        SnesLobbyRow row;
        if (!snes_lobby_list_get(i, &row))
            continue;
        if (strcmp(row.game_name, "Super Mario World") == 0 &&
            strcmp(row.game_version, SNES_GAME_VERSION) == 0)
            ++count;
    }
    return count > SMW_IOS_LOBBY_MAX_ROOMS ? SMW_IOS_LOBBY_MAX_ROOMS : count;
}

int smw_ios_lobby_room_get(int index, SmwIOSLobbyRoom *out)
{
    int i, count = 0;
    if (!out || index < 0)
        return 0;
    memset(out, 0, sizeof(*out));
    for (i = 0; i < snes_lobby_list_count(); ++i) {
        SnesLobbyRow row;
        if (!snes_lobby_list_get(i, &row))
            continue;
        if (strcmp(row.game_name, "Super Mario World") != 0 ||
            strcmp(row.game_version, SNES_GAME_VERSION) != 0)
            continue;
        if (count++ != index)
            continue;
        snprintf(out->lobby_id, sizeof(out->lobby_id), "%s", row.lobby_id);
        snprintf(out->name, sizeof(out->name), "%s", row.name);
        out->player_count = row.player_count;
        out->max_slots = row.max_slots;
        out->has_password = row.has_password;
        return 1;
    }
    return 0;
}

int smw_ios_lobby_host(const char *room_name, const char *password)
{
    SnesLobbyMatchCaps caps;
    if (!rnet_lobby_ready()) {
        lobby_error("Wait for the online lobby server to finish connecting before hosting.");
        return -1;
    }
    default_match_caps(&caps);
    lobby_error("");
    return snes_lobby_create(room_name && room_name[0] ? room_name : "SMW Co-op",
                             "Super Mario World", SNES_GAME_VERSION,
                             password ? password : "", "0.0.0.0:7777",
                             &caps, 2);
}

int smw_ios_lobby_join(const char *lobby_id, const char *password)
{
    if (!rnet_lobby_ready() || !lobby_id || !lobby_id[0]) {
        lobby_error("Connect first and choose a valid room.");
        return -1;
    }
    lobby_error("");
    return snes_lobby_join(lobby_id, password ? password : "", "0.0.0.0:7778");
}

int smw_ios_lobby_set_ready(int ready)
{
    if (ready && !smw_ios_game_netplay_ready()) {
        lobby_error("Load the verified ROM and finish native co-op startup before marking this device ready.");
        return -1;
    }
    if (!snes_lobby_in_lobby()) {
        lobby_error("Join a room before changing readiness.");
        return -1;
    }
    return snes_lobby_set_ready(ready ? 1 : 0);
}

int smw_ios_lobby_start(void)
{
    SnesLobbyMatchCaps caps;
    if (!smw_ios_game_netplay_ready()) {
        lobby_error("Load the verified ROM and finish native co-op startup before starting.");
        return -1;
    }
    if (!snes_lobby_in_lobby() || !snes_lobby_is_host()) {
        lobby_error("Only the room host can start the match.");
        return -1;
    }
    if (!snes_lobby_all_ready()) {
        lobby_error("Both players must be ready before the host starts.");
        return -1;
    }
    default_match_caps(&caps);
    {
        const SnesLobbyMatchCaps *settled = snes_lobby_match_caps();
        if (settled && settled->valid)
            caps = *settled;
    }
    if (!caps.rollback) {
        lobby_error("This room is not configured for deterministic rollback.");
        return -1;
    }
    lobby_error("");
    return snes_lobby_request_start(&caps);
}

int smw_ios_lobby_leave(void)
{
    if (snes_netplay_active())
        snes_netplay_shutdown();
    if (!snes_lobby_in_lobby())
        return 0;
    (void)snes_lobby_set_ready(0);
    return snes_lobby_leave();
}

int smw_ios_lobby_consume_launch(void)
{
    SnesLobbyJoinInfo join;
    SnesNetplayConfig cfg;
    const SnesLobbyMatchCaps *caps;
    int rc;

    if (!snes_lobby_launch_pending() || !smw_ios_game_netplay_ready())
        return 0;
    memset(&join, 0, sizeof(join));
    if (!snes_lobby_try_fill_launch(&join))
        return 0;

    snes_netplay_config_defaults(&cfg);
    snes_netplay_apply_env(&cfg);
    cfg.enabled = 1;
    cfg.local_slot = join.local_slot;
    cfg.slot_count = join.player_count > 0 ? join.player_count : 2;
    cfg.spectator = join.local_is_spectator ? 1 : 0;
    cfg.spectator_wire_slot = snes_lobby_local_wire_slot();
    cfg.session_id = join.session_id ? join.session_id : 1u;
    cfg.transport = 0; /* The shared lobby chooses ICE / relay / host transport. */
    cfg.transport_host = join.transport_host ? 1 : 0;
    cfg.transport_ice_hub = join.transport_ice_hub ? 1 : 0;
    cfg.force_input_relay = join.force_input_relay ? 1 : 0;
    snprintf(cfg.bind_hostport, sizeof(cfg.bind_hostport), "%s", join.bind_hostport);
    snprintf(cfg.peer_hostport, sizeof(cfg.peer_hostport), "%s", join.peer_hostport);

    caps = snes_lobby_match_caps();
    if (!caps || !caps->valid || !caps->rollback) {
        lobby_error("The lobby did not negotiate a deterministic rollback session.");
        snes_lobby_clear_launch_pending();
        (void)snes_lobby_set_ready(0);
        return -1;
    }
    cfg.rollback = 1;
    if (caps->input_delay >= 0 && caps->input_delay <= 20)
        cfg.input_delay = caps->input_delay;
    if (caps->input_prediction >= 2 && caps->input_prediction <= 32)
        cfg.input_prediction = caps->input_prediction;
    cfg.force_turn = caps->force_turn ? 1 : 0;

    snes_netplay_connect_wait_reset();
    rc = snes_netplay_start(&cfg);
    if (rc != 0) {
        char message[192];
        snprintf(message, sizeof(message), "Could not start the online rollback session (error %d).", rc);
        lobby_error(message);
        snes_lobby_clear_launch_pending();
        (void)snes_lobby_set_ready(0);
        return -1;
    }

    snes_lobby_clear_launch_pending();
    lobby_error("");
    return 1;
}

int smw_ios_lobby_snapshot(SmwIOSLobbySnapshot *out)
{
    if (!out)
        return -1;
    memset(out, 0, sizeof(*out));
    out->connected = snes_lobby_connected();
    out->server_ready = rnet_lobby_ready();
    out->in_lobby = snes_lobby_in_lobby();
    out->is_host = snes_lobby_is_host();
    out->local_ready = snes_lobby_local_ready();
    out->all_ready = snes_lobby_all_ready();
    out->member_count = snes_lobby_member_count();
    out->launch_pending = snes_lobby_launch_pending();
    out->netplay_active = snes_netplay_active();
    out->rollback_active = snes_netplay_rollback_active();
    out->simulation_tick = snes_netplay_sim_tick();
    snprintf(out->error, sizeof(out->error), "%s", g_lobby_error);
    return 0;
}

const char *smw_ios_lobby_last_error(void)
{
    return g_lobby_error;
}
