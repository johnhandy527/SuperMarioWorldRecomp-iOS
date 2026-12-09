# Super Mario World

Native Super Mario World with adaptive widescreen, native simultaneous co-op,
MSU-1 music, Gameplay Diagnostics and the optional Captain Falcon controller.
The engine owns building, the launcher and release packaging.

```
python snesrecomp/tools/build_game.py --help
python snesrecomp/tools/package_game.py --help
```

Build dependencies are declared in `build-requirements.txt`. The shared build
bundles the Falcon asset extractor. Select the original supported Super Mario
World image in the launcher. For Falcon, select your supported Super Smash Bros.
image in Mods; the application extracts its required content automatically.
MSU-1 music is selected through its Mods resource picker.

Generation runs renderer hooks, native co-op hooks and guarded Falcon overrides,
in that order. Generated code and original game images stay outside Git.

Native co-op remains a mod in the ordinary executable. The older experimental
IPS co-op executable uses the same engine entry with `--metadata title-coop.json`
and a separate build directory. Its CFG is assembled in the build tree and its
committed IPS is applied only to the in-memory cartridge. Its existing
widescreen limitation remains; this source migration does not qualify that mode.

## iPadOS Time Trial

Before choosing a ROM, enable **Time Trial** on the native iPadOS start screen.
The timer starts on the first active level frame and stops when a goal tape or
keyhole exit begins. It is measured from deterministic simulation frames, not
wall-clock time, and shows the current run beside the local best. Best times are
stored per translevel and player count in the active save namespace. A
personal-best run also stores its frame-by-frame controller inputs and both
players' positions. From the overworld, **Play Best Replay (Next Run)** arms the
recording for the next entry into that same level and roster; playback feeds
the recorded inputs back through the game simulation. During a live run, a
translucent pixel-art ghost character follows the saved best-run position in
the game view (cyan for P1 and magenta for P2 in co-op), while the HUD reports
the positional difference from the saved ghost. **In-house Staff Ghosts** are
recorded by arming a real run from the Time Trial HUD; the completed run is
saved separately from the personal-best replay with its own checksum and
level/player-count key. A saved Staff Ghost can be selected in place of the
personal-best ghost and is tinted gold. No pre-filled or fabricated staff
times are shipped; each record must be captured by completing the level in-game. Replay files
include a checksum and are replaced atomically with a new best. A replay is
available only for runs recorded after this feature is installed.
Time Trial and its local replay recorder are disabled automatically when an
online netplay session starts so speculative rollback frames cannot create a
false personal best.


Official Nintendo records are a separate, signed-import category; they are not
created from in-house staff runs or personal bests. The SOF1 package importer
validates bounds, level/roster metadata, payload integrity and a trusted
publisher signature before persisting a record. It intentionally fails closed
until a rights-authorized publisher supplies records and the app installs that
publisher's authenticated Ed25519 trust key. See
`docs/OFFICIAL_TIME_TRIAL_RECORDS.md` for the package contract. No Nintendo
record or Nintendo trust key is bundled with this project.

## Acknowledgements

This port did not start from scratch. It stands on prior
reverse-engineering and emulation work, and we're grateful for it:

- **[IsoFrieze/SMWDisX](https://github.com/IsoFrieze/SMWDisX)** — the
  Super Mario World disassembly used as the basis for this port. SMWDisX
  is the source of the symbol names, the RAM/variable map, and the
  per-bank function boundaries, and it serves as the differential
  conformance oracle for the recompiled output (see
  [`tools/smwdisx_compare.py`](tools/smwdisx_compare.py) and the vendored
  `SMWDisX/` clone). SMWDisX in turn credits mikeyk's original 2013
  disassembly and loveemu's SPC700 sound-engine work.
- **[snesrev](https://github.com/snesrev)** (`snesrev/smw`,
  `snesrev/zelda3`) — the runner and surrounding ecosystem were heavily
  based on the snesrev reverse-engineered ports: the "port the CPU code
  to C, emulate the rest of the silicon, verify against a reference
  emulator" model, the C runtime structure, and the SPC-image audio path.
- The C SNES hardware core under `snesrecomp/runner/src/snes/` derives
  from **[LakeSnes](https://github.com/elzo-d/LakeSnes)** (elzo-d), the
  emulator snesrev's projects vendor, with algorithms credited inline to
  **snes9x**.

See the [snesrecomp framework](https://github.com/mstan/snesrecomp)
README for the full framework-side attribution.


## License

For this project's code covered by the [PolyForm Noncommercial License](LICENSE),
[PERMISSIONS.md](PERMISSIONS.md) grants standing permission for voluntary
donations, sponsorships, and advertising revenue, including support for broader
development initiatives. Payment must not buy access to the software, games
built with it, or their updates, features, or game content, including early access.

Matthew Stanley has authority from the relevant copyright holders to grant
these permissions for the project's PolyForm-covered code. Third-party
components and code explicitly licensed under other terms retain those terms.

PolyForm Noncommercial 1.0.0. See `LICENSE`. Code in this repo is original
except where noted in **Acknowledgements** above; vendored dependencies under
`third_party/` (and the `SMWDisX/` disassembly clone) retain their own
licenses.

The SMW ROM and any data extracted from it are **not** in this
repo and are not licensed for redistribution.
