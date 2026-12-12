#pragma once

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "snes_netplay.h"

/*
 * Build the exact SNES netplay configuration used by the native iOS
 * Direct-IP adapter. Both app processes sample their local controller 0;
 * local_slot determines whether that device supplies simulated seat 0 or 1.
 * TCP's negotiated session ID is mandatory and shared by both UDP peers.
 */
static inline int smw_ios_netplay_configure_direct_ip(
    SnesNetplayConfig *config, int is_host, const char *peer_host,
    uint16_t tcp_port, uint32_t session_id) {
  unsigned udp_port = (unsigned)tcp_port + 1u;
  if (!config || (is_host != 0 && is_host != 1) || tcp_port == 0 ||
      udp_port > 65535u || session_id == 0 ||
      (!is_host && (!peer_host || !peer_host[0])))
    return -1;

  snes_netplay_config_defaults(config);
  config->enabled = 1;
  config->local_slot = is_host ? 0 : 1;
  config->slot_count = 2;
  config->input_player = 0;
  config->input_delay = 2;
  config->rollback = 1;
  config->transport = 2; /* Force direct LAN UDP; do not silently select ICE. */
  config->session_id = session_id;

  if (is_host) {
    if (snprintf(config->bind_hostport, sizeof(config->bind_hostport),
                 "0.0.0.0:%u", udp_port) >=
        (int)sizeof(config->bind_hostport))
      return -1;
    config->peer_hostport[0] = '\0';
  } else {
    if (snprintf(config->bind_hostport, sizeof(config->bind_hostport), ":0") >=
        (int)sizeof(config->bind_hostport))
      return -1;
    if (snprintf(config->peer_hostport, sizeof(config->peer_hostport),
                 "%s:%u", peer_host, udp_port) >=
        (int)sizeof(config->peer_hostport))
      return -1;
  }
  return 0;
}
