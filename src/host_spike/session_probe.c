#include "session_probe.h"
#include "coop_session.h"
#include <stdlib.h>

int smw_host_session_diagnostic(void) {
    CoopSession session = {0};
    void *snapshot = NULL;
    int ok = 0;
    if (!coop_session_init(&session, 2, 60)) return 0;
    if (!coop_session_begin_frame(&session, true) ||
        !coop_session_resolve(&session)) goto done;
    size_t size = coop_session_save_size(&session);
    if (!size || !(snapshot = malloc(size))) goto done;
    if (!coop_session_save(&session, snapshot, size)) goto done;
    if (!coop_session_begin_frame(&session, true) || session.frame != 2) goto done;
    if (!coop_session_load(&session, snapshot, size)) goto done;
    ok = session.frame == 1 && session.player_count == 2 &&
         session.ticks_per_second == 60;
done:
    free(snapshot);
    coop_session_destroy(&session);
    return ok;
}
