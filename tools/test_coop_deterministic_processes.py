#!/usr/bin/env python3
"""Run two independent co-op snapshot simulations concurrently and compare digests."""
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
EXE = ROOT / "build-coop-tests" / "coop_session_test.exe"

def main():
    if not EXE.is_file():
        raise SystemExit(f"missing test executable: {EXE}")
    peers = [subprocess.Popen([str(EXE)], cwd=ROOT, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
             for _ in range(2)]
    outputs = [p.communicate(timeout=60)[0] for p in peers]
    codes = [p.returncode for p in peers]
    if codes != [0, 0]:
        for i, output in enumerate(outputs):
            print(f"peer {i} (exit {codes[i]}):\\n{output}")
        raise SystemExit("independent co-op simulation process failed")
    pattern = re.compile(r"co-op snapshot digest: ([0-9a-f]{16})")
    digests = []
    for i, output in enumerate(outputs):
        match = pattern.search(output)
        if not match:
            print(outputs[i])
            raise SystemExit(f"peer {i} did not emit a snapshot digest")
        digests.append(match.group(1))
    if digests[0] != digests[1]:
        raise SystemExit(f"two-process digest mismatch: {digests}")
    print(f"two independent processes converged: {digests[0]}")

if __name__ == "__main__":
    main()
