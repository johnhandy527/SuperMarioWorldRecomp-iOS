#include "mods/coop/coop_machine.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { INPUT_RIGHT=1u, INPUT_LEFT=2u, INPUT_JUMP=4u, INPUT_ACTION=0x80u };

typedef struct InputFrame { uint32_t player[2]; } InputFrame;

static bool safe_placement(const CoopPlayer *returning,const CoopPlayer *anchor,
                           int32_t *x,int32_t *y,void *context) {
    (void)returning;(void)context;
    if(anchor->life!=COOP_PLAYING)return false;
    *x=anchor->x;*y=anchor->y;return true;
}

static void initialize(CoopMachine *m) {
    assert(coop_machine_init(m,2));
    m->session.primary=0;
    m->session.players[0].character=0; /* Mario */
    m->session.players[1].character=3; /* distinct playable character slot */
    m->session.players[0].x=96;m->session.players[1].x=112;
    m->session.players[0].y=m->session.players[1].y=160;
    m->session.players[0].reserve=1;
    m->session.players[0].power=COOP_FIRE;
    m->room=0x1234;m->level=0x20;m->previous_mode=0x14;
    m->room_initialized=true;m->mounts_initialized=true;
    CoopEntity *pickup=coop_machine_spawn_entity(m,COOP_ENTITY_NORMAL,0,0x74);
    CoopEntity *enemy=coop_machine_spawn_entity(m,COOP_ENTITY_NORMAL,1,0x0f);
    CoopEntity *mount=coop_machine_spawn_entity(m,COOP_ENTITY_NORMAL,8,0x35);
    assert(pickup&&enemy&&mount);
    mount->owner=1;mount->flags=COOP_ENTITY_RIDDEN;mount->mount_valid=true;
    m->session.players[1].mount=mount->id;
    m->actors[0].input_seat=4;m->actors[1].input_seat=9;
    assert(m->actors[0].player==0 && m->actors[1].player==1);
}

static void commit_actions(CoopMachine *m) {
    CoopSession *s=&m->session;
    for(size_t i=0;i<s->action_count;++i) {
        const CoopAction *a=&s->actions[i];
        switch(a->kind) {
        case COOP_ACTION_PICKUP:
            ++s->coins;s->score+=100u+a->value;
            coop_machine_forget_entity(m,a->entity);
            break;
        case COOP_ACTION_ENEMY_DAMAGE:
            s->score+=200u+a->value;
            coop_machine_forget_entity(m,a->entity);
            break;
        case COOP_ACTION_STOMP_BOUNCE: {
            CoopPlayer *p=coop_player(s,a->player);assert(p);p->y-=3;
            break;
        }
        case COOP_ACTION_ON_OFF:
            m->room^=0x100u;
            break;
        case COOP_ACTION_DROP_OBJECT:
        case COOP_ACTION_DETACH_MOUNT: {
            CoopEntity *e=coop_machine_entity(m,a->entity);
            if(e){e->owner=COOP_NO_PLAYER;e->flags=0;}
            break;
        }
        default:
            /* Death, damage, checkpoint and exit policy mutations are made
             * atomically by coop_session_resolve itself. */
            break;
        }
    }
}

static void run_frame(CoopMachine *m,const InputFrame *input,unsigned frame) {
    CoopSession *s=&m->session;
    assert(coop_session_begin_frame(s,true));
    for(unsigned id=0;id<2;++id) {
        CoopPlayer *p=coop_player(s,id);assert(p);
        uint32_t held=input->player[id];
        coop_player_input(p,held,INPUT_ACTION);
        if(p->life==COOP_PLAYING) {
            if(held&INPUT_RIGHT)p->x+=2;
            if(held&INPUT_LEFT)p->x-=2;
            if(held&INPUT_JUMP)p->y-=1;
        }
        CoopActor *actor=coop_machine_actor(m,id);assert(actor);
        /* Packed native guest-image bytes are not indexed by WRAM address. */
        actor->guest.bytes[0]=(uint8_t)p->x;
        actor->guest.bytes[1]=(uint8_t)((uint32_t)p->x>>8);
        actor->guest.bytes[2]=(uint8_t)p->y;
        actor->guest.bytes[3]=(uint8_t)((uint32_t)p->y>>8);
        actor->guest.bytes[4]=(uint8_t)(frame*13u+held+id);
    }

    if(frame==3) {
        CoopEntity *e=coop_machine_entity_slot(m,COOP_ENTITY_NORMAL,0);assert(e);
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_PICKUP,0,e->id,5,0,9}));
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_PICKUP,1,e->id,5,0,2}));
    } else if(frame==5) {
        CoopEntity *e=coop_machine_entity_slot(m,COOP_ENTITY_NORMAL,1);assert(e);
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_ENEMY_CONTACT,0,e->id,10,COOP_EVENT_STOMP,4}));
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_ENEMY_CONTACT,1,e->id,10,0,1}));
    } else if(frame==7) {
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_ON_OFF,0,77,0,0,0}));
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_ON_OFF,1,77,0,0,0}));
    } else if(frame==9) {
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_CHECKPOINT,0,COOP_NO_ENTITY,2,0,0}));
    } else if(frame==12) {
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_DAMAGE,0,COOP_NO_ENTITY,0,0,0}));
    } else if(frame==15) {
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_DEATH,1,COOP_NO_ENTITY,0,0,0}));
    } else if(frame==16) {
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_DEATH_FINISHED,1,COOP_NO_ENTITY,0,0,0}));
    } else if(frame==18) {
        CoopPlayer *returning=coop_player(s,1);assert(returning);
        returning->recovery_ticks=0;
        assert(coop_session_recover(s,safe_placement,NULL));
    } else if(frame==22) {
        assert(coop_session_event(s,(CoopEvent){COOP_EVENT_EXIT,0,COOP_NO_ENTITY,3,COOP_EVENT_SECRET,0}));
    }
    assert(coop_session_resolve(s));
    commit_actions(m);
}

static InputFrame input_for(unsigned frame,bool predicted) {
    InputFrame in={{0,0}};
    in.player[0]=(frame%5u==0?INPUT_JUMP:0u) |
                 (frame%3u==0?INPUT_RIGHT:INPUT_LEFT);
    in.player[1]=(frame%4u==0?INPUT_JUMP:0u) |
                 (frame%2u==0?INPUT_RIGHT:INPUT_LEFT);
    /* Frame 20 arrives late from player 1, after recovery. Prediction is
     * neutral; the authoritative/corrected input is RIGHT. */
    if(predicted && frame==20)in.player[1]=0;
    return in;
}

static void run_range(CoopMachine *m,unsigned first,unsigned last,bool predicted) {
    for(unsigned frame=first;frame<=last;++frame) {
        InputFrame in=input_for(frame,predicted);
        run_frame(m,&in,frame);
    }
}

static uint32_t digest(CoopMachine *m) {
    uint32_t value=0;assert(coop_machine_digest(m,&value));return value;
}

static void deterministic_delayed_input_replay(void) {
    CoopMachine reference={0},rollback={0};
    initialize(&reference);initialize(&rollback);

    run_range(&reference,0,22,false);
    run_range(&rollback,0,6,true);

    size_t snapshot_size=coop_machine_save_size(&rollback);
    assert(snapshot_size>0);
    uint8_t *snapshot=malloc(snapshot_size);assert(snapshot);
    assert(coop_machine_save(&rollback,snapshot,snapshot_size));

    run_range(&rollback,7,22,true);
    uint32_t predicted_digest=digest(&rollback);
    uint32_t reference_digest=digest(&reference);
    assert(predicted_digest!=reference_digest);

    /* Restore the agreed frame-6 snapshot, then replay frame 10 with the
     * late authoritative input instead of the neutral prediction. */
    assert(coop_machine_load(&rollback,snapshot,snapshot_size));
    free(snapshot);
    run_range(&rollback,7,22,false);
    uint32_t corrected_digest=digest(&rollback);
    assert(corrected_digest==reference_digest);

    assert(rollback.session.outcome==COOP_CLEAR);
    assert(rollback.session.checkpoint==2);
    assert(rollback.session.coins==1 && rollback.session.score>=300);
    assert(rollback.session.players[1].life==COOP_PLAYING);
    assert(rollback.session.players[1].mount==COOP_NO_ENTITY);
    assert(coop_machine_entity_slot(&rollback,COOP_ENTITY_NORMAL,8)==NULL ||
           coop_machine_entity_slot(&rollback,COOP_ENTITY_NORMAL,8)->owner==COOP_NO_PLAYER);

    /* Exercise a subsequent room/level transition after the clear. */
    rollback.level=0x21;rollback.room=0x1235;rollback.room_initialized=true;
    coop_session_restart(&rollback.session);
    assert(rollback.session.outcome==COOP_CONTINUE);
    assert(coop_session_begin_frame(&rollback.session,true));
    assert(coop_session_resolve(&rollback.session));
    uint32_t next_level_digest=digest(&rollback);
    assert(next_level_digest!=corrected_digest);

    coop_machine_destroy(&reference);coop_machine_destroy(&rollback);
}

int main(void) {
    deterministic_delayed_input_replay();
    puts("co-op replay: delayed/corrected input, snapshot restore, state digest, pickup/enemy/mount/death/recovery/level-clear scenarios passed");
    return 0;
}
