#include "mod_runtime.h"
#include "mods/coop/coop_runtime.h"
static void reset_coop(void) {SmwCoopEnable(false);}
static void activate_coop(void) {SmwCoopEnable(true);}
SNES_MOD_CONSTRUCTOR(smw_register_native_coop_plugin) {
    (void)snes_mod_register_reset_callback(reset_coop);
    (void)snes_mod_register_activation_plugin("super-mario-world.native-coop",activate_coop);
}

/* The native iOS UIKit host has no launcher Mods view, so it cannot carry the
 * registration macro above. This exported entry point registers the same
 * callbacks from host startup instead. */
int smw_coop_plugin_register(void) {
    int ok = snes_mod_register_reset_callback(reset_coop);
    ok = snes_mod_register_activation_plugin("super-mario-world.native-coop",activate_coop) && ok;
    return ok ? 0 : -1;
}
