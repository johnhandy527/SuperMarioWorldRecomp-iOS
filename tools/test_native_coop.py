#!/usr/bin/env python3
"""Compile/run the native co-op policy tests without a ROM or running game."""
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build-coop-tests'

def main():
    BUILD.mkdir(exist_ok=True)
    compiler = 'C:/msys64/mingw64/bin/gcc.exe' if os.name == 'nt' else shutil.which('cc')
    if not compiler:
        raise SystemExit('A C11 compiler is required')
    sources = ['src/mods/coop/coop_session.c',
               'src/mods/coop/coop_state.c', 'src/mods/coop/coop_guest.c',
               'src/mods/coop/coop_machine.c', 'src/mods/coop/coop_terrain.c']
    for name, test_source in [
        ('coop_session_test', 'test/coop/session_test.c'),
        ('coop_deterministic_replay_test', 'test/coop/deterministic_replay_test.c'),
    ]:
        exe = BUILD / (name + ('.exe' if os.name == 'nt' else ''))
        subprocess.run([compiler, '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
                        '-Isrc', *sources, test_source, '-o', str(exe)],
                       cwd=ROOT, check=True)
        subprocess.run([str(exe)], cwd=ROOT, check=True)

if __name__ == '__main__':
    main()
