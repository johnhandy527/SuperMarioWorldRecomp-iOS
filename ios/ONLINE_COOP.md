# iPad online co-op

The iPad app uses a platform-neutral C bridge (`src/ios/smw_ios_lobby_bridge.*`)
over the same SNES lobby client and recomp-net backend used by the shared
desktop waiting-room integration. UIKit does not own the wire protocol.

## Current flow

1. Start the ROM-backed game, then choose **Online Co-op**.
2. Connect with a display name. The server URL is optional; blank uses the
   shared lobby client's configured default.
3. Host a two-player room, browse listed rooms, or join by room ID. Password
   protected rooms prompt for their password.
4. Both players toggle Ready. The host can request Start Match only after
   the shared lobby reports every player ready.
5. The bridge consumes the server launch payload, constructs the framework
   `SnesNetplayConfig`, and starts the existing SNES netplay/rollback facade.
   The game simulation is held while a player is seated in the waiting room.

## Transport and match identity

The iOS CMake configuration enables recomp-net ICE for hosted online rooms.
The bridge publishes a two-seat match with rollback enabled, input delay 2,
and prediction runway 6. Both peers must use a compatible game build and
verified ROM. The lobby server remains responsible for room membership and
host-authoritative launch; the netplay session handles the actual game input
transport and rollback.

## Boundaries

- This is a native waiting-room flow, not a custom matchmaking service.
- Room list refresh is explicit; open Online Co-op again and choose Browse
  Rooms after Refresh Rooms completes.
- The current UI supports two player seats and does not expose spectators,
  automatch, chat, mod transfer, or advanced relay controls.
- A successful room launch is not proof that WAN ICE/TURN works on every
  network. Transport behavior still needs validation in the target iPadOS
  runtime and supported network environments.
- No signed iPad build, real lobby-server connection, or live session has
  been executed in this environment.

See `ios/PHYSICAL_VALIDATION.md` for the device acceptance checklist.