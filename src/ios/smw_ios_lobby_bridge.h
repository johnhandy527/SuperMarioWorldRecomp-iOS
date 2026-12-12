#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SMW_IOS_LOBBY_MAX_ROOMS 16
#define SMW_IOS_LOBBY_ID_CAP 64
#define SMW_IOS_LOBBY_NAME_CAP 64

typedef struct SmwIOSLobbyRoom {
    char lobby_id[SMW_IOS_LOBBY_ID_CAP];
    char name[SMW_IOS_LOBBY_NAME_CAP];
    int player_count;
    int max_slots;
    int has_password;
} SmwIOSLobbyRoom;

typedef struct SmwIOSLobbySnapshot {
    int connected;
    int server_ready;
    int in_lobby;
    int is_host;
    int local_ready;
    int all_ready;
    int member_count;
    int launch_pending;
    int netplay_active;
    int rollback_active;
    uint32_t simulation_tick;
    char error[192];
} SmwIOSLobbySnapshot;

/* Shared, platform-neutral bridge over snes_lobby_client + snes_netplay. */
int smw_ios_lobby_connect(const char *websocket_url, const char *display_name);
void smw_ios_lobby_pump(void);
void smw_ios_lobby_disconnect(void);
int smw_ios_lobby_refresh(void);
int smw_ios_lobby_room_count(void);
int smw_ios_lobby_room_get(int index, SmwIOSLobbyRoom *out);
int smw_ios_lobby_host(const char *room_name, const char *password);
int smw_ios_lobby_join(const char *lobby_id, const char *password);
int smw_ios_lobby_set_ready(int ready);
int smw_ios_lobby_start(void);
int smw_ios_lobby_leave(void);
int smw_ios_lobby_consume_launch(void);
int smw_ios_lobby_snapshot(SmwIOSLobbySnapshot *out);
const char *smw_ios_lobby_last_error(void);

#ifdef __cplusplus
}
#endif
