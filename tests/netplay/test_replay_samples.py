#!/usr/bin/env python3
"""Unit tests for comparing actual saved SMW replay input samples."""
from pathlib import Path
import tempfile

from compare_replay_samples import compare, load_samples


HEADER = """SMWREPLAY 2
BUILD test-build
ROM 1234abcd
MODS 00000000
RECORDS V
"""


def write(root: Path, name: str, inputs: tuple[str, ...]) -> Path:
    path = root / name
    body = "".join(f"I {i} {sample} 1 256 1.3333333333333333 0 2\n" for i, sample in enumerate(inputs))
    path.write_text(HEADER + body + "H 3 deadbeef\n", encoding="utf-8")
    return path


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="smw-replay-samples-") as tmp:
        root = Path(tmp)
        clean = write(root, "clean.replay", ("00000000", "00000100", "00000200"))
        corrected = write(root, "corrected.replay", ("00000000", "00000100", "00000200"))
        predicted = write(root, "predicted.replay", ("00000000", "00000000", "00000200"))
        assert len(load_samples(clean)[1]) == 3
        assert compare(clean, corrected) == []
        assert any("sample 1 differs" in failure for failure in compare(clean, predicted))
        shorter = write(root, "shorter.replay", ("00000000", "00000100"))
        assert any("sample count differs" in failure for failure in compare(clean, shorter))
    print("saved replay samples: match, corrected-input mismatch, and truncation checks passed")


if __name__ == "__main__":
    main()
