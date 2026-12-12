/* ROM-free policy replay: this exercises the native co-op state, not the
 * framework rollback driver, guest emulation, transport, or presentation. */
#include "mods/coop/coop_machine.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct Snapshot {
    unsigned char *data;
    size_t size;
} Snapshot;

static Snapshot capture(const CoopMachine *m) {
    Snapshot s = {NULL, coop_machine_save_size(m)};
    assert(s.size && (s.data = malloc(s.size)));
    assert(coop_machine_save(m, s.data, s.size));
    return s;
}

static bool safe(const CoopPlayer *p, const CoopPlayer *anchor,
                 int32_t *x, int32_t *y, void *context) {
    (void)p; (void)context;
    *x = anchor->x; *y = anchor->y;
    return true;
}

/* Test inputs drive events directly: real guest collision/hook code is not
 * involved. The shorter clock keeps the recovery case bounded. */
static void tick(CoopMachine *m, unsigned frame, unsigned remote) {
    CoopSession *s = &m->session;
    assert(coop_session_begin_frame(s, true));
    coop_player_input(&s->players[0], frame == 1, 1);
    coop_player_input(&s->players[1], remote, 1);
    m->actors[1].guest.bytes[0] = (uint8_t)remote;
    if (frame == 1) {
        assert(coop_session_event(s, (CoopEvent){COOP_EVENT_PICKUP, 0, 42, 2, 0, 9}));
        if (remote)
            assert(coop_session_event(s, (CoopEvent){COOP_EVENT_PICKUP, 1, 42, 2, 0, 1}));
    }
    if (frame == 2 && remote)
        assert(coop_session_event(s, (CoopEvent){COOP_EVENT_DEATH, 1, 0, 0, 0, 0}));
    if (frame == 3 && s->players[1].life == COOP_DYING)
        assert(coop_session_event(s, (CoopEvent){COOP_EVENT_DEATH_FINISHED, 1, 0, 0, 0, 0}));
    assert(coop_session_resolve(s));
    assert(coop_session_recover(s, safe, NULL));
}

int main(void) {
    enum { FRAMES = 6 };
    const unsigned actual[FRAMES] = {1, 1, 0, 0, 0, 0};
    Snapshot expected[FRAMES];
    CoopMachine baseline = {0}, predicted = {0};
    assert(coop_machine_init(&baseline, 2));
    baseline.session.ticks_per_second = 1;
    baseline.session.players[0].x = 30;
    baseline.session.players[0].y = 40;
    Snapshot initial = capture(&baseline);
    assert(coop_machine_load(&predicted, initial.data, initial.size));

    for (unsigned i = 0; i < FRAMES; ++i) {
        tick(&baseline, i + 1, actual[i]);
        if (i == 0) {
            assert(baseline.session.action_count == 1);
            assert(baseline.session.actions[0].kind == COOP_ACTION_PICKUP);
            assert(baseline.session.actions[0].player == 1);
        }
        if (i == 1) assert(baseline.session.players[1].life == COOP_DYING);
        if (i == 2) assert(baseline.session.players[1].life == COOP_DEATH_BUBBLE);
        if (i == 5) {
            assert(baseline.session.players[1].life == COOP_PLAYING);
            assert(baseline.session.players[1].x == 30 && baseline.session.players[1].y == 40);
        }
        expected[i] = capture(&baseline);
    }

    /* Predict no remote input, then receive the correct input and rewind. */
    for (unsigned i = 0; i < 3; ++i) tick(&predicted, i + 1, 0);
    Snapshot wrong = capture(&predicted);
    assert(wrong.size != expected[2].size || memcmp(wrong.data, expected[2].data, wrong.size));
    free(wrong.data);
    assert(coop_machine_load(&predicted, initial.data, initial.size));
    for (unsigned i = 0; i < FRAMES; ++i) {
        tick(&predicted, i + 1, actual[i]);
        Snapshot replay = capture(&predicted);
        assert(replay.size == expected[i].size);
        assert(!memcmp(replay.data, expected[i].data, replay.size));
        free(replay.data);
        free(expected[i].data);
    }
    free(initial.data);
    coop_machine_destroy(&baseline);
    coop_machine_destroy(&predicted);
    puts("co-op policy rollback: corrected input replays pickup and recovery state");
    return 0;
}
