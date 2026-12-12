#include "host_spike/engine_slice_probe.h"
#include "snes/joypad.h"
#include "snes/snes.h"
#include "smw_renderer.h"
#include <stdio.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "failed at line %d: %s\n", __LINE__, #x); return 1; } } while (0)

int main(void) {
  CHECK(smw_host_engine_slice_diagnostic());
  Snes snes = {0};
  joypad_reset_state();
  snes.input1_currentState = 0x005;
  joypad_write_strobe(&snes, 1);
  joypad_write_strobe(&snes, 0);
  CHECK(joypad_read_serial(&snes, 0) == 1);
  CHECK(joypad_read_serial(&snes, 0) == 0);
  CHECK(joypad_read_serial(&snes, 0) == 1);
  joypad_auto_read(&snes);
  CHECK(joypad_auto_read_reg_addr(&snes, 0x4219) == 0xa0);
  SmwVideoSettings settings = {false, true, 0};
  SmwViewport view = SmwCalculateViewport(&settings, 1920, 1080, kSnesDisplayAspect_Crt4x3);
  CHECK(view.width == 256 && view.extra == 0);
  int x, y, w, h;
  SmwDestination(view, 1920, 1080, &x, &y, &w, &h);
  CHECK(x == 240 && y == 0 && w == 1440 && h == 1080);
  puts("engine input and title geometry slice passed");
  return 0;
}
