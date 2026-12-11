/* No-ROM iOS setup-host validation stubs.
 *
 * The setup-host executable cannot run generated SMW code: it has no
 * ROM-derived funcs.h/variables.h or dispatch table. Keep the platform host
 * and title descriptor linkable for SDK validation without pretending this
 * is a playable game build. A ROM-backed build compiles smw_rtl.c and
 * smw_00.c instead of this file.
 */
#include "smw_rtl.h"

uint32_t SmwFrameDriverDiagnosticState(void) {
    return 0;
}

void SmwRestoreFrameDriverDiagnosticState(uint32_t state) {
    (void)state;
}

/* The generated game's per-frame entry points. SmwDrawPpuFrame() is still
 * defined by smw_rtl.c in a desktop setup-host build (that file is only
 * removed from the iOS source list), so it is not stubbed here. */
void RunOneFrameOfGame(void) {
}
void SmwRunHostFrame(uint32_t inputs) {
    (void)inputs;
}

/* The following title adapters require ROM-generated funcs.h/variables.h or
 * the SDL desktop presentation layer. They are intentionally inert in a
 * setup-host binary, which cannot execute guest gameplay. */
#include "mods/falcon/smw_falcon_combat_apply.h"
#include "mods/falcon/smw_falcon_presentation_runtime.h"
#include "mods/falcon/smw_falcon_audio.h"
#include "mods/smw_falcon_plugin.h"
#include <string.h>

void smw_falcon_combat_ledger_update(SmwFalconCombatLedger *ledger,
                                     int move_state, int attack_active) {
    (void)move_state;
    (void)attack_active;
    if (ledger) memset(ledger, 0, sizeof(*ledger));
}
int smw_falcon_combat_apply(CpuState *cpu, const ForeignAttackHitbox *attack,
                            float facing, SmwFalconCombatLedger *ledger,
                            ForeignCollisionResult *out_collision) {
    (void)cpu; (void)attack; (void)facing; (void)ledger;
    if (out_collision) memset(out_collision, 0, sizeof(*out_collision));
    return 0;
}
int smw_falcon_combat_apply_blocks_only(CpuState *cpu,
                                        const ForeignAttackHitbox *attack,
                                        float facing,
                                        SmwFalconCombatLedger *ledger) {
    (void)cpu; (void)attack; (void)facing; (void)ledger;
    return 0;
}
int smw_falcon_combat_release_dive(CpuState *cpu,
                                   SmwFalconCombatLedger *ledger,
                                   ForeignCollisionResult *out_collision) {
    (void)cpu; (void)ledger;
    if (out_collision) memset(out_collision, 0, sizeof(*out_collision));
    return 0;
}
int smw_falcon_combat_dive_snap_delta(const CpuState *cpu,
                                      const SmwFalconCombatLedger *ledger,
                                      int *out_dx, int *out_dy) {
    (void)cpu; (void)ledger;
    if (out_dx) *out_dx = 0;
    if (out_dy) *out_dy = 0;
    return 0;
}

int smw_falcon_presentation_activate(const char *owner_rom_path) {
    (void)owner_rom_path;
    return 0;
}
void smw_falcon_presentation_reset(void) {}
void smw_falcon_presentation_audio_ready(void) {}
void smw_falcon_presentation_prepare_ppu(Ppu *ppu) { (void)ppu; }
void smw_falcon_presentation_finalize_ppu_oam(Ppu *ppu) { (void)ppu; }
void smw_falcon_presentation_present(uint8_t *pixels, size_t pitch,
                                     int width, int height) {
    (void)pixels; (void)pitch; (void)width; (void)height;
}
int smw_falcon_presentation_is_active(void) { return 0; }
int smw_falcon_presentation_root_delta(const char *animation, float frame,
                                       float *delta_y, float *delta_z) {
    (void)animation; (void)frame;
    if (delta_y) *delta_y = 0.0f;
    if (delta_z) *delta_z = 0.0f;
    return 0;
}
float smw_falcon_presentation_foot_anchor_y(int player_screen_y) {
    return (float)player_screen_y + 32.0f;
}
void smw_falcon_presentation_reanchor_oam_group(uint8_t *entries,
                                                unsigned count,
                                                int anchor_x, int anchor_y) {
    (void)entries; (void)count; (void)anchor_x; (void)anchor_y;
}
void smw_falcon_presentation_reanchor_ppu_oam_group(Ppu *ppu,
                                                    unsigned first,
                                                    unsigned count,
                                                    int anchor_x,
                                                    int anchor_y) {
    (void)ppu; (void)first; (void)count; (void)anchor_x; (void)anchor_y;
}
unsigned smw_falcon_presentation_normal_sprite_ppu_slot(uint8_t oam_offset) {
    return 64u + (unsigned)oam_offset / 4u;
}
int smw_falcon_presentation_stunned_shell_ppu_slot(uint8_t restored_offset,
                                                    unsigned *out_slot) {
    (void)restored_offset;
    if (out_slot) *out_slot = 0;
    return 0;
}
FalconPresentationPose smw_falcon_presentation_pose_for_state(
    int state, unsigned state_frame, float facing) {
    (void)state; (void)state_frame; (void)facing;
    return (FalconPresentationPose){FALCON_PRESENT_IDLE, 0.0f, 1};
}
void smw_falcon_restore_selection(int restored_foreign_state) {
    (void)restored_foreign_state;
}
/* SmwFalconOnStateLoaded() is not stubbed here. The Falcon adapter under
 * overrides/falcon is always compiled (CMakeLists.txt globs overrides) and
 * defines the real hook, which only resets host latches. A second definition
 * in this file collides with it at link time. */
