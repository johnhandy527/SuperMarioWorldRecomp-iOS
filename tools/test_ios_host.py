#!/usr/bin/env python3
"""Build the C components of the iOS host without an Apple SDK or ROM."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    compiler = os.environ.get('CC') or shutil.which('cc')
    if not compiler:
        raise SystemExit('A C11 compiler is required')
    with tempfile.TemporaryDirectory(prefix='smw-ios-host-') as directory:
        for name, sources in (
            ('session', ['ios/tests/diagnostic_test.c',
                         'src/host_spike/session_probe.c',
                         'src/mods/coop/coop_session.c',
                         'src/mods/coop/coop_state.c']),
            ('engine', ['ios/tests/engine_slice_test.c',
                        'src/host_spike/engine_slice_probe.c',
                        'snesrecomp/runner/src/snes/joypad.c',
                        'src/smw_video.c']),
        ):
            executable = Path(directory) / name
            subprocess.run([compiler, '-std=c11', '-Wall', '-Wextra', '-Werror',
                            '-Isrc', '-Isrc/host_spike', '-Isrc/mods/coop',
                            '-Isnesrecomp/runner/src', *sources,
                            '-lm', '-o', str(executable)], cwd=ROOT, check=True)
            subprocess.run([str(executable)], cwd=ROOT, check=True)


if __name__ == '__main__':
    main()
