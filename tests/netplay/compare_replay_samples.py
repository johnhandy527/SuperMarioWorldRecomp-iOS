#!/usr/bin/env python3
"""Compare the actual saved input records in two SMW diagnostic replay files.

The shared replay format writes one "I <frame> <packed-input> ..." record for
each recorded execution. Comparing these records catches a replay that reaches
the same timer/end-state while containing a different corrected input history.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import sys


IDENTITY_LINES = ("SMWREPLAY ", "BUILD ", "ROM ", "MODS ", "RECORDS ")


def load_samples(path: Path):
    lines = path.read_text(encoding="utf-8").splitlines()
    if not lines or not lines[0].startswith(IDENTITY_LINES[0]):
        raise ValueError(f"{path}: missing SMWREPLAY header")
    identity = tuple(line for line in lines if line.startswith(IDENTITY_LINES))
    if len(identity) != len(IDENTITY_LINES):
        raise ValueError(f"{path}: incomplete replay identity header")
    samples = []
    seen = set()
    for line_no, line in enumerate(lines, 1):
        if not line.startswith("I "):
            continue
        fields = line.split()
        if len(fields) < 3:
            raise ValueError(f"{path}:{line_no}: malformed input sample")
        try:
            frame = int(fields[1], 10)
            int(fields[2], 16)
        except ValueError as exc:
            raise ValueError(f"{path}:{line_no}: invalid frame or packed input") from exc
        if frame in seen:
            raise ValueError(f"{path}:{line_no}: duplicate input sample for frame {frame}")
        seen.add(frame)
        # Preserve the complete sample payload, including the title's encoded
        # settings after the packed two-player input word.
        samples.append((frame, " ".join(fields[2:])))
    if not samples:
        raise ValueError(f"{path}: no saved I input-sample records")
    return identity, samples


def compare(reference: Path, corrected: Path) -> list[str]:
    ref_identity, ref_samples = load_samples(reference)
    got_identity, got_samples = load_samples(corrected)
    failures = []
    if ref_identity != got_identity:
        failures.append("replay identity differs (build, ROM, mods, or record layout)")
    limit = min(len(ref_samples), len(got_samples))
    for index in range(limit):
        if ref_samples[index] != got_samples[index]:
            rf, rv = ref_samples[index]
            gf, gv = got_samples[index]
            failures.append(
                f"sample {index} differs: reference frame {rf}={rv!r}; "
                f"corrected frame {gf}={gv!r}"
            )
            break
    if len(ref_samples) != len(got_samples):
        failures.append(
            f"sample count differs: reference {len(ref_samples)}, "
            f"corrected {len(got_samples)}"
        )
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path, help="clean reference .replay file")
    parser.add_argument("corrected", type=Path, help="saved replay after rollback correction")
    args = parser.parse_args()
    try:
        failures = compare(args.reference, args.corrected)
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2
    if failures:
        print("FAIL: corrected replay samples do not match the clean reference")
        for failure in failures:
            print(f" - {failure}")
        return 1
    _, samples = load_samples(args.corrected)
    print(f"PASS: all {len(samples)} saved input samples match the clean reference")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
