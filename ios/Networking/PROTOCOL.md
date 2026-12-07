# Direct IP control-channel handshake (v1)

This first milestone defines the client-side TCP join handshake. The default UI destination is `192.168.1.100:24872`, but users may edit both fields.

## Wire format

UTF-8, one newline-terminated ASCII control line per message:

1. Client connects to the host's TCP port.
2. Client sends `SMWNET/1 JOIN\n`.
3. Host sends exactly one of:
   - `SMWNET/1 ACCEPT\n`
   - `SMWNET/1 REJECT <reason>\n`
4. Client rejects unknown responses, responses larger than 1024 bytes, and handshakes that do not complete within 10 seconds.

The connection remains open after acceptance as a future session-control channel. This version does not define UDP input packets, game identity negotiation, player assignment, state synchronization, or rollback traffic. Those must be added before the connection can be treated as online gameplay.

## Current implementation boundary

`SMWDirectIPClient` is the iOS join-side TCP client only. A matching host listener is not included in this change. The app can attempt the specified connection and report the actual socket/handshake result; it cannot complete an accepted join until a compatible host implementation is running.

## Host behavior

The iPadOS host binds TCP port `24872` by default on its available network interfaces. It accepts one peer at a time. A valid join request receives `SMWNET/1 ACCEPT\\n`; a second peer receives `SMWNET/1 REJECT BUSY\\n`. Invalid, oversized, and 10-second timed-out requests receive a `REJECT` response before the host closes that connection. The host listener is independent of the game simulation at this stage; it does not exchange gameplay packets.


## UDP gameplay transport and rollback

The TCP control channel pairs with the framework's existing RNet direct-LAN UDP
transport. TCP uses the configured port (default 24872); UDP uses TCP port + 1
(default 24873). The host binds UDP on all interfaces and learns the guest
endpoint from the first valid RNet packet. The guest binds an ephemeral local
UDP port and dials the host's paired UDP port. Session seats are fixed: host is
slot 0 / player 1, guest is slot 1 / player 2. Both sides start the same
two-seat framework session with rollback requested; the existing
`snes_netplay_poll_admit`, published-input, finish-frame, and replay-callback
path remains authoritative. This is direct LAN transport, not internet/NAT
traversal.
