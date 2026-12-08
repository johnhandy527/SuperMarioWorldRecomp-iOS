#!/usr/bin/env python3
"""Build and run the generated-game rollback replay test against a local ROM."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

def run(argv, cwd, env):
    print("+ " + subprocess.list2cmdline([str(x) for x in argv]), flush=True)
    subprocess.run([str(x) for x in argv], cwd=cwd, env=env, check=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rom", type=Path, required=True,
                        help="locally held, identity-matching Super Mario World ROM")
    parser.add_argument("--build-dir", type=Path, required=True)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--profile", choices=("quick", "release"), default="quick")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()

    rom = args.rom.expanduser().resolve()
    if not rom.is_file():
        parser.error(f"ROM does not exist: {rom}")
    build_dir = args.build_dir.expanduser().resolve()
    cache = args.cache.expanduser().resolve()
    builder = ROOT / "snesrecomp" / "tools" / "build_game.py"
    if not builder.is_file():
        parser.error("initialize the snesrecomp submodule before building")

    run([sys.executable, builder, "--title", ROOT, "--rom", rom,
         "--build-dir", build_dir, "--cache", cache, "--profile", args.profile,
         "--jobs", str(args.jobs),
         "--define=-DSMW_ROM_ROLLBACK_REPLAY_TEST=1"],
        cwd=ROOT, env=os.environ.copy())

    metadata = json.loads((ROOT / "title.json").read_text(encoding="utf-8"))
    executable = metadata.get("program_name", metadata["executable"])
    if os.name == "nt":
        executable += ".exe"
    binary = build_dir / executable
    if not binary.is_file():
        raise SystemExit(f"built test executable not found: {binary}")

    # Isolate all save roots and generated runtime state from the user's saves.
    with tempfile.TemporaryDirectory(prefix="smw-rom-rollback-") as work:
        env = os.environ.copy()
        env["SM_REPLAY_RECORD"] = "0"
        run([binary, rom], cwd=Path(work), env=env)

if __name__ == "__main__":
    main()
