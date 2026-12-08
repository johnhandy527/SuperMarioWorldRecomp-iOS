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

void SmwDrawPpuFrame(void) {
}

void RunOneFrameOfGame(void) {
}
