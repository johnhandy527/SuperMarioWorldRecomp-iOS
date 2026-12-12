#include "smw_ios_netplay_config.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

/* The production facade supplies this. The test isolates and checks the
 * iOS adapter's configuration mapping without linking the generated game. */
void snes_netplay_config_defaults(SnesNetplayConfig *cfg) {
  memset(cfg, 0, sizeof(*cfg));
  cfg->input_player = -1;
  cfg->input_delay = 2;
  cfg->rollback = 1;
  cfg->session_id = 1;
}

int main(void) {
  SnesNetplayConfig host, guest;
  const uint32_t session = 0x91a2b3c4u;

  assert(smw_ios_netplay_configure_direct_ip(&host, 1, NULL, 24872, session) == 0);
  assert(host.enabled == 1 && host.local_slot == 0 && host.slot_count == 2);
  assert(host.input_player == 0 && host.input_delay == 2 && host.rollback == 1);
  assert(host.transport == 2 && host.session_id == session);
  assert(strcmp(host.bind_hostport, "0.0.0.0:24873") == 0);
  assert(host.peer_hostport[0] == '\0');

  assert(smw_ios_netplay_configure_direct_ip(&guest, 0, "127.0.0.1", 24872, session) == 0);
  assert(guest.enabled == 1 && guest.local_slot == 1 && guest.slot_count == 2);
  assert(guest.input_player == 0 && guest.input_delay == 2 && guest.rollback == 1);
  assert(guest.transport == 2 && guest.session_id == session);
  assert(strcmp(guest.bind_hostport, ":0") == 0);
  assert(strcmp(guest.peer_hostport, "127.0.0.1:24873") == 0);
  assert(host.session_id == guest.session_id);

  assert(smw_ios_netplay_configure_direct_ip(&guest, 0, NULL, 24872, session) != 0);
  assert(smw_ios_netplay_configure_direct_ip(&guest, 0, "127.0.0.1", 0, session) != 0);
  assert(smw_ios_netplay_configure_direct_ip(&guest, 0, "127.0.0.1", 65535, session) != 0);
  assert(smw_ios_netplay_configure_direct_ip(&guest, 0, "127.0.0.1", 24872, 0) != 0);
  assert(smw_ios_netplay_configure_direct_ip(&guest, 2, "127.0.0.1", 24872, session) != 0);

  puts("PASS iOS Direct-IP adapter maps TCP session to matching Host/Join RNet config");
  return 0;
}
