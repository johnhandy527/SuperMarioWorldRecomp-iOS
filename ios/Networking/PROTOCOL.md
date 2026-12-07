# Direct IP control-channel handshake (v1)

This protocol defines the direct-IP TCP control handshake and its paired framework UDP gameplay session. The default UI destination is `192.168.1.100:24872`, but users may edit both fields.

## Wire format

UTF-8, one newline-terminated ASCII control line per message:

1. Client connects to the host's TCP port.
2. Client sends `SMWNET/1 JOIN\n`.
3. Host sends exactly one of:
   - `SMWNET/1 ACCEPT\n`
   - `SMWNET/1 REJECT <reason>\n`
4. Client rejects unknown responses, responses larger than 1024 bytes, and handshakes that do not complete within 10 seconds.

The TCP connection remains open as the session-control channel. After both devices have booted the same compatible game, they start the framework's RNet UDP transport on TCP port + 1. RNet owns input packets, compatibility checks, frame admission, and rollback traffic; this app does not define a second gameplay packet format.

## Current implementation boundary

`SMWDirectIPClient` and `SMWDirectIPHost` implement the TCP control channel. The host accepts one peer and the guest receives an explicit accept/reject result. The control handshake alone is not proof of gameplay connectivity; the UDP RNet session must also reach its running state.

## Host behavior

The iPadOS host binds the configured TCP port (default `24872`) on available interfaces and accepts one peer at a time. A valid join request receives `SMWNET/1 ACCEPT\\n`; a second peer receives `SMWNET/1 REJECT BUSY\\n`. Invalid, oversized, and 10-second timed-out requests are rejected. After the game is initialized, the host binds UDP on TCP port + 1 (default `24873`) and learns the guest endpoint from the first valid RNet packet. The guest binds an ephemeral local UDP port and dials the host's paired UDP port.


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
