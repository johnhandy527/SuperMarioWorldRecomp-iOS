#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SMW_IOS_LOBBY_MAX_ROOMS 32
#define SMW_IOS_LOBBY_MAX_MEMBERS 8

typedef struct SmwIOSLobbyRoom {
    char id[40];
    char name[64];
    int players;
    int max_players;
    int has_password;
} SmwIOSLobbyRoom;

typedef struct SmwIOSLobbyMember {
    char name[64];
    int slot;
    int ready;
    int is_host;
} SmwIOSLobbyMember;

typedef struct SmwIOSLobbySnapshot {
    int connected;
    int service_ready;
    int in_lobby;
    int is_host;
    int local_ready;
    int all_ready;
    int room_count;
    int member_count;
    int session_started;
    int launch_pending;
    char display_name[64];
    char status[192];
    char lobby_id[40];
    SmwIOSLobbyRoom rooms[SMW_IOS_LOBBY_MAX_ROOMS];
    SmwIOSLobbyMember members[SMW_IOS_LOBBY_MAX_MEMBERS];
} SmwIOSLobbySnapshot;

/* Platform-neutral C bridge. Call pump/snapshot on the UI thread. */
int smw_ios_lobby_connect(const char *display_name, const char *websocket_url);
int smw_ios_lobby_refresh(void);
int smw_ios_lobby_host(const char *room_name);
int smw_ios_lobby_join(const char *lobby_id, const char *password);
int smw_ios_lobby_set_ready(int ready);
int smw_ios_lobby_start(void);
void smw_ios_lobby_leave(void);
void smw_ios_lobby_disconnect(void);
void smw_ios_lobby_pump(void);
void smw_ios_lobby_snapshot(SmwIOSLobbySnapshot *out);

#ifdef __cplusplus
}
#endif
