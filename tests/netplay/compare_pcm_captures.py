#!/usr/bin/env python3
"""Compare deterministic PCM WAV captures from clean and impaired sessions."""
from __future__ import annotations

import argparse
import hashlib
import json
import wave
from pathlib import Path


def read_capture(path: Path):
    with wave.open(str(path), "rb") as wav:
        if wav.getcomptype() != "NONE":
            raise ValueError(f"{path}: compressed WAV is not supported")
        metadata = {
            "channels": wav.getnchannels(),
            "sample_rate": wav.getframerate(),
            "sample_width": wav.getsampwidth(),
            "frames": wav.getnframes(),
        }
        pcm = wav.readframes(wav.getnframes())
    if metadata["sample_width"] != 2:
        raise ValueError(f"{path}: expected signed 16-bit PCM, got {metadata['sample_width'] * 8}-bit")
    if len(pcm) != metadata["frames"] * metadata["channels"] * metadata["sample_width"]:
        raise ValueError(f"{path}: truncated PCM payload")
    return metadata, pcm


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--allow-length-difference", action="store_true",
                        help="compare the common prefix only; still report differing frame counts")
    args = parser.parse_args()
    try:
        ref_meta, ref_pcm = read_capture(args.reference)
        got_meta, got_pcm = read_capture(args.candidate)
    except (OSError, EOFError, wave.Error, ValueError) as exc:
        parser.error(str(exc))
    if any(ref_meta[k] != got_meta[k] for k in ("channels", "sample_rate", "sample_width")):
        print(json.dumps({"result": "FAIL", "reason": "format_mismatch",
                          "reference": ref_meta, "candidate": got_meta}, indent=2))
        return 1
    same_length = ref_meta["frames"] == got_meta["frames"]
    equal = ref_pcm == got_pcm if same_length else (
        args.allow_length_difference and
        ref_pcm[:min(len(ref_pcm), len(got_pcm))] == got_pcm[:min(len(ref_pcm), len(got_pcm))]
    )
    report = {
        "result": "PASS" if equal and (same_length or args.allow_length_difference) else "FAIL",
        "format": {k: ref_meta[k] for k in ("channels", "sample_rate", "sample_width")},
        "reference_frames": ref_meta["frames"],
        "candidate_frames": got_meta["frames"],
        "reference_sha256": hashlib.sha256(ref_pcm).hexdigest(),
        "candidate_sha256": hashlib.sha256(got_pcm).hexdigest(),
        "byte_identical": ref_pcm == got_pcm,
    }
    print(json.dumps(report, indent=2))
    return 0 if report["result"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
