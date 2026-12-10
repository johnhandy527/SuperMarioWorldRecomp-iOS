#!/usr/bin/env python3
"""Guard the iOS co-op boot path against desktop/iOS startup drift."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "src/ios/smw_ios_game.c").read_text(encoding="utf-8")


def before(source: str, first: str, second: str) -> None:
    a = source.find(first)
    b = source.find(second)
    assert a >= 0, f"missing startup operation: {first}"
    assert b >= 0, f"missing startup operation: {second}"
    assert a < b, f"{first} must happen before {second}"


def main() -> None:
    assert '#ifdef SMW_COOP_BUILD\n#include "coop_patch.h"' in SOURCE
    assert '#include "host_paths.h"' in SOURCE
    assert 'malloc((size_t)ctx->rom_size)' in SOURCE
    assert 'memcpy(patched_rom, ctx->rom, (size_t)ctx->rom_size)' in SOURCE
    assert 'snesrecomp_install_dir_path("assets/patches/smw_coop.ips"' in SOURCE
    assert 'CoopApplyPatch(&patched_rom, &patched_size, patch_path)' in SOURCE

    # Identity is checked against the original stock ROM; patching must finish
    # before the shared engine initializes the cartridge.
    before(SOURCE, "snes_rom_identity_check_image(", "CoopApplyPatch(")
    before(SOURCE, "CoopApplyPatch(", "snesrecomp_host_engine_boot(")

    # Match desktop ready(): select and create the dedicated save root before
    # co-op storage discovery/initial SRAM reads.
    before(SOURCE, 'RtlSetSaveRoot("saves/ips-coop")', "SmwCoopPrepareStorage()")
    before(SOURCE, "RtlEnsureSaveDir();", "SmwCoopPrepareStorage()")

    assert "free(patched_rom);" in SOURCE
    assert "ctx->rom = patched_rom;" in SOURCE
    print("iOS co-op IPS/save-root startup contract passed")


if __name__ == "__main__":
    main()
