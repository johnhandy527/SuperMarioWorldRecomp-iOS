#!/usr/bin/env python3
"""Compile/run the ROM-free ROM-identity and IPS-application tests."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / 'snesrecomp/runner/src'


def main():
    compiler = 'C:/msys64/mingw64/bin/gcc.exe' if os.name == 'nt' else shutil.which('cc')
    if not compiler:
        raise SystemExit('A C11 compiler is required')
    with tempfile.TemporaryDirectory(prefix='smw-rom-loading-ips-') as tmp:
        exe = Path(tmp) / ('rom_loading_ips.exe' if os.name == 'nt' else 'rom_loading_ips')
        subprocess.run([
            compiler, '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
            '-ffunction-sections', '-fdata-sections',
            '-Isrc', '-Isnesrecomp/runner/src',
            '-Isnesrecomp/external/shared-cores/recomp-mod-core/include',
            'test/rom/rom_loading_ips_test.c', 'test/rom/sha256_compute_shim.c',
            'src/coop_patch.c',
            str(RUNNER / 'rom_identity.c'),
            # Not runner/src/sha256.c: it delegates to rmod_sha256_bytes in
            # recomp-mod-core's C++ runtime.cpp. The shim above provides the
            # same sha256_compute() contract via rmod_sha256_compute().
            str(ROOT / 'snesrecomp/external/shared-cores/recomp-mod-core/src/rmod_sha256.c'),
            str(RUNNER / 'sha1.c'), str(RUNNER / 'crc32.c'),
            str(RUNNER / 'content_patch.c'),
            '-Wl,--gc-sections', '-o', str(exe)], cwd=ROOT, check=True)
        subprocess.run([str(exe)], cwd=ROOT, check=True)


if __name__ == '__main__':
    main()
