#include "engine_slice_probe.h"
#include "snes/joypad.h"
#include "snes/snes.h"
#include "smw_renderer.h"

/* Diagnostic only: joypad state is global; do not call during simulation. */
int smw_host_engine_slice_diagnostic(void) {
    Snes snes = {0};
    int ok;
    joypad_reset_state();
    snes.input1_currentState = 0x005;
    joypad_write_strobe(&snes, 1);
    joypad_write_strobe(&snes, 0);
    ok = joypad_read_serial(&snes, 0) == 1;
    ok &= joypad_read_serial(&snes, 0) == 0;
    ok &= joypad_read_serial(&snes, 0) == 1;
    joypad_auto_read(&snes);
    ok &= joypad_auto_read_reg_addr(&snes, 0x4219) == 0xa0;
    joypad_reset_state();
    SmwVideoSettings settings = {false, true, 0};
    SmwViewport view = SmwCalculateViewport(&settings, 1920, 1080, kSnesDisplayAspect_Crt4x3);
    int x, y, w, h;
    SmwDestination(view, 1920, 1080, &x, &y, &w, &h);
    return ok && view.width == 256 && view.extra == 0 &&
           x == 240 && y == 0 && w == 1440 && h == 1080;
}
