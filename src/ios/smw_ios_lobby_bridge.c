#include "smw_ios_lobby_bridge.h"

#include <stdio.h>
#include <string.h>

#include "netplay/snes_netplay.h"
#include "netplay/snes_lobby_client.h"

static char g_display_name[64];
static char g_status[192] = "Connect to the online lobby service.";
static int g_session_started;
static int g_launch_attempted;
static int g_connection_ready;
static int g_transport_running;

static void set_status(const char *message) {
    snprintf(g_status, sizeof(g_status), "%s", message ? message : "");
}

int smw_ios_lobby_connect(const char *display_name, const char *websocket_url) {
    if (!display_name || !display_name[0]) {
        set_status("Enter a player name first.");
        return -1;
    }
    snprintf(g_display_name, sizeof(g_display_name), "%s", display_name);
    snes_lobby_configure();
    snes_lobby_set_game_identity("Super Mario World Co-op", SNES_GAME_VERSION);
    snes_lobby_set_display_name(g_display_name);
    const char *url = websocket_url && websocket_url[0]
        ? websocket_url : snes_lobby_default_url();
    if (snes_lobby_connect(url) != 0) {
        set_status("Could not connect to the lobby service.");
        return -1;
    }
    set_status("Connecting to the lobby service…");
    return 0;
}

int smw_ios_lobby_refresh(void) {
    if (!snes_lobby_connected() || !rnet_lobby_ready()) {
        set_status("Connect to the lobby service first.");
        return -1;
    }
    snes_lobby_request_list();
    set_status("Refreshing available rooms…");
    return 0;
}

int smw_ios_lobby_host(const char *room_name) {
    if (!snes_lobby_connected() || !rnet_lobby_ready()) {
        set_status("Connect to the lobby service first.");
        return -1;
    }
    if (!room_name || !room_name[0]) {
        set_status("Enter a room name.");
        return -1;
    }
    SnesLobbyMatchCaps caps;
    memset(&caps, 0, sizeof(caps));
    caps.valid = 1;
    caps.input_delay = 2;
    caps.rollback = 1;
    caps.input_prediction = 6;
    if (snes_lobby_create(room_name, "Super Mario World Co-op",
                          snes_lobby_game_version(), NULL, "0.0.0.0:7777",
                          &caps, 2) != 0) {
        set_status("The room could not be created.");
        return -1;
    }
    set_status("Creating room…");
    return 0;
}

int smw_ios_lobby_join(const char *lobby_id, const char *password) {
    if (!snes_lobby_connected() || !rnet_lobby_ready()) {
        set_status("Connect to the lobby service first.");
        return -1;
    }
    if (!lobby_id || !lobby_id[0]) {
        set_status("Select a room to join.");
        return -1;
    }
    if (snes_lobby_join(lobby_id, password ? password : "", "0.0.0.0:0") != 0) {
        set_status("The room join request could not be sent.");
        return -1;
    }
    set_status("Joining room…");
    return 0;
}

int smw_ios_lobby_set_ready(int ready) {
    if (!snes_lobby_in_lobby()) {
        set_status("Join a room before changing readiness.");
        return -1;
    }
    if (snes_lobby_local_is_spectator()) {
        set_status("Spectators cannot ready up.");
        return -1;
    }
    if (snes_lobby_set_ready(ready != 0) != 0) {
        set_status("The readiness change could not be sent.");
        return -1;
    }
    set_status(ready ? "Ready state sent." : "Not ready.");
    return 0;
}

int smw_ios_lobby_start(void) {
    if (!snes_lobby_in_lobby() || !snes_lobby_is_host()) {
        set_status("Only the room host can start the match.");
        return -1;
    }
    if (!snes_lobby_all_ready()) {
        set_status("Waiting for every player to ready up.");
        return -1;
    }
    const SnesLobbyMatchCaps *caps = snes_lobby_match_caps();
    if (!caps || !caps->valid) {
        set_status("The room has no verified match settings.");
        return -1;
    }
    if (snes_lobby_request_start(caps) != 0) {
        set_status("The launch request was rejected.");
        return -1;
    }
    set_status("Starting the shared session…");
    return 0;
}

void smw_ios_lobby_leave(void) {
    if (g_session_started) snes_netplay_shutdown();
    g_session_started = 0;
    g_launch_attempted = 0;
    g_transport_running = 0;
    if (snes_lobby_in_lobby()) snes_lobby_leave();
    set_status("You left the room.");
}

void smw_ios_lobby_disconnect(void) {
    if (g_session_started) snes_netplay_shutdown();
    g_session_started = 0;
    g_launch_attempted = 0;
    g_connection_ready = 0;
    g_transport_running = 0;
    snes_lobby_disconnect();
    set_status("Disconnected from online play.");
}

void smw_ios_lobby_pump(void) {
    if (snes_lobby_connected()) snes_lobby_pump();
    int ready = snes_lobby_connected() && rnet_lobby_ready();
    if (ready && !g_connection_ready)
        set_status("Connected. Refresh rooms or host a room.");
    else if (!snes_lobby_connected() && g_connection_ready)
        set_status("Lobby connection lost.");
    g_connection_ready = ready;
    if (!snes_lobby_connected()) return;
    if (g_session_started) {
        int return_requested = snes_netplay_return_to_lobby_requested();
        int peer_timed_out = snes_netplay_peer_disconnected(10000);
        int transport_failed = snes_netplay_ice_failed();
        if (return_requested || peer_timed_out || transport_failed) {
            const char *refusal = return_requested ? snes_netplay_refusal() : NULL;
            if (peer_timed_out)
                snes_netplay_log_peer_disconnect(10000);
            snes_netplay_shutdown();
            g_session_started = 0;
            g_launch_attempted = 0;
            g_transport_running = 0;
            snes_netplay_clear_return_to_lobby();
            snes_lobby_clear_launch_pending();
            if (snes_lobby_in_lobby())
                (void)snes_lobby_set_ready(0);
            if (refusal && refusal[0])
                set_status("Match returned to the room after a compatibility/state refusal. Check both builds and ROMs, then ready up again.");
            else
                set_status("Peer disconnected or transport failed. The room is retained; both players can ready up and start a fresh match.");
            return;
        }
        if (snes_netplay_is_running() && !g_transport_running) {
            g_transport_running = 1;
            set_status("Peer transport connected. Online match is running.");
        }
        return;
    }
    if (!snes_lobby_launch_pending() || g_launch_attempted) return;

    SnesLobbyJoinInfo launch;
    memset(&launch, 0, sizeof(launch));
    if (!snes_lobby_try_fill_launch(&launch)) return;

    if (launch.player_count != 2) {
        snes_lobby_clear_launch_pending();
        (void)snes_lobby_set_ready(0);
        set_status("This iPad build supports exactly two player seats. Choose a two-seat room.");
        return;
    }

    SnesNetplayConfig cfg;
    snes_netplay_config_defaults(&cfg);
    cfg.enabled = 1;
    cfg.local_slot = launch.local_slot;
    cfg.slot_count = 2;
    cfg.input_player = -1;
    cfg.session_id = launch.session_id;
    snprintf(cfg.bind_hostport, sizeof(cfg.bind_hostport), "%s", launch.bind_hostport);
    snprintf(cfg.peer_hostport, sizeof(cfg.peer_hostport), "%s", launch.peer_hostport);
    cfg.transport = launch.transport_ice_hub ? 1 : 0;
    cfg.force_input_relay = launch.force_input_relay;
    cfg.transport_host = launch.transport_host;
    cfg.transport_ice_hub = launch.transport_ice_hub;
    const SnesLobbyMatchCaps *caps = snes_lobby_match_caps();
    if (caps && caps->valid) {
        cfg.input_delay = caps->input_delay > 0 ? caps->input_delay : 2;
        cfg.input_prediction = caps->input_prediction;
        cfg.rollback = caps->rollback;
        cfg.force_turn = caps->force_turn;
    }
    g_launch_attempted = 1;
    if (snes_netplay_start(&cfg) != 0) {
        snes_lobby_clear_launch_pending();
        g_launch_attempted = 0;
        set_status("Room launch was received, but the network session could not start. Check ICE/network configuration.");
        return;
    }
    g_session_started = 1;
    g_transport_running = 0;
    snes_lobby_clear_launch_pending();
    set_status("Online session launched. Establishing peer connection…");
}

void smw_ios_lobby_snapshot(SmwIOSLobbySnapshot *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->connected = snes_lobby_connected();
    out->service_ready = out->connected && rnet_lobby_ready();
    out->in_lobby = snes_lobby_in_lobby();
    out->is_host = out->in_lobby && snes_lobby_is_host();
    out->local_ready = out->in_lobby && snes_lobby_local_ready();
    out->all_ready = out->in_lobby && snes_lobby_all_ready();
    out->session_started = g_session_started;
    out->launch_pending = snes_lobby_launch_pending();
    snprintf(out->display_name, sizeof(out->display_name), "%s", g_display_name);
    snprintf(out->status, sizeof(out->status), "%s", g_status);
    if (!out->in_lobby) {
        int count = snes_lobby_list_count();
        if (count > SMW_IOS_LOBBY_MAX_ROOMS) count = SMW_IOS_LOBBY_MAX_ROOMS;
        for (int i = 0; i < count; ++i) {
            SnesLobbyRow row;
            if (!snes_lobby_list_get(i, &row)) continue;
            SmwIOSLobbyRoom *dst = &out->rooms[out->room_count++];
            snprintf(dst->id, sizeof(dst->id), "%s", row.lobby_id);
            snprintf(dst->name, sizeof(dst->name), "%s", row.name);
            dst->players = row.player_count;
            dst->max_players = row.max_slots;
            dst->has_password = row.has_password;
        }
    } else {
        const SnesLobbyJoinInfo *join = snes_lobby_join_info();
        if (join) snprintf(out->lobby_id, sizeof(out->lobby_id), "%s", join->lobby_id);
        int count = snes_lobby_member_count();
        if (count > SMW_IOS_LOBBY_MAX_MEMBERS) count = SMW_IOS_LOBBY_MAX_MEMBERS;
        for (int i = 0; i < count; ++i) {
            SnesLobbyMember member;
            if (!snes_lobby_member_get(i, &member)) continue;
            SmwIOSLobbyMember *dst = &out->members[out->member_count++];
            snprintf(dst->name, sizeof(dst->name), "%s", member.display_name);
            dst->slot = member.slot;
            dst->ready = member.ready;
            dst->is_host = snes_lobby_member_is_host(&member);
        }
    }
}
