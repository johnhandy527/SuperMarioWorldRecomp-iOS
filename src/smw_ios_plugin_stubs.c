/* Native iOS has no SDL desktop Falcon activation dialog/plugin. The
 * runtime restore hook remains part of the shared save-state contract; since
 * Falcon's desktop plugin is not registered on iOS, selection restoration is
 * intentionally a no-op. */
#include "mods/smw_falcon_plugin.h"

void smw_falcon_restore_selection(int restored_foreign_state) {
    (void)restored_foreign_state;
}
