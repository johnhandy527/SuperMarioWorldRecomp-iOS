#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "ios/ios_host.h"

typedef struct HostProbe {
  unsigned frame_calls;
  unsigned present_attempts;
  unsigned missing_drawables;
  unsigned active_changes;
  int drawable_available;
} HostProbe;

static int start(void *opaque) { (void)opaque; return 0; }
static int run_frame(void *opaque, uint32_t p1, uint32_t p2) {
  HostProbe *probe = (HostProbe *)opaque;
  assert(p1 == 0x12u && p2 == 0x34u);
  ++probe->frame_calls;
  if (probe->frame_calls == 1) return SNES_IOS_FRAME_STALLED;
  if (probe->frame_calls == 2) return SNES_IOS_FRAME_ADVANCED;
  return SNES_IOS_FRAME_ERROR;
}
static void present(void *opaque) {
  /* Model CAMetalLayer returning no drawable. Presentation is deliberately
   * non-authoritative and cannot roll back or suppress a completed tick. */
  HostProbe *probe = (HostProbe *)opaque;
  ++probe->present_attempts;
  if (!probe->drawable_available) {
    ++probe->missing_drawables;
    return;
  }
}
static void set_active(void *opaque, int active) {
  (void)active;
  ++((HostProbe *)opaque)->active_changes;
}
static void stop(void *opaque) { (void)opaque; }

int main(void) {
  HostProbe probe = { .drawable_available = 0 };
  const SnesIOSHostGame game = {
    "frame-clock-test", &probe,
    {start, run_frame, present, set_active, stop}
  };
  SnesIOSHostState host;
  memset(&host, 0, sizeof(host));

  assert(snesrecomp_ios_host_start(&host, &game) == 0);
  snesrecomp_ios_host_set_touch(&host, 0, 0x12u);
  snesrecomp_ios_host_set_controller(&host, 1, 0x34u);

  /* Network admission stall: render may still be attempted, but no tick. */
  assert(snesrecomp_ios_host_iterate(&host) == 1);
  assert(host.simulation_frames == 0);
  assert(probe.frame_calls == 1 && probe.present_attempts == 1);
  assert(probe.missing_drawables == 1);

  /* One admitted simulation frame advances exactly once. */
  assert(snesrecomp_ios_host_iterate(&host) == 1);
  assert(host.simulation_frames == 1);
  assert(probe.frame_calls == 2 && probe.present_attempts == 2);
  assert(probe.missing_drawables == 2);
  assert(probe.drawable_available == 0);

  /* App suspension: display callbacks may still arrive, but do not simulate. */
  snesrecomp_ios_host_set_active(&host, 0);
  assert(snesrecomp_ios_host_iterate(&host) == 1);
  assert(host.simulation_frames == 1);
  assert(probe.frame_calls == 2 && probe.present_attempts == 3);
  assert(probe.missing_drawables == 3);

  /* Resume continues at the next tick; it does not catch up elapsed time. */
  snesrecomp_ios_host_set_active(&host, 1);
  assert(snesrecomp_ios_host_iterate(&host) == 0);
  assert(host.simulation_frames == 1);
  assert(probe.frame_calls == 3 && probe.present_attempts == 3);
  assert(probe.active_changes == 3);

  snesrecomp_ios_host_stop(&host);
  puts("ios host frame clock: passed");
  return 0;
}
