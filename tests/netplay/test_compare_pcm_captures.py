from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from compare_pcm_captures import main as compare_main


class PcmCaptureComparisonTests(unittest.TestCase):
    def _write_wav(self, path: Path, samples: bytes, frames: int) -> None:
        with wave.open(str(path), "wb") as wav:
            wav.setnchannels(2)
            wav.setsampwidth(2)
            wav.setframerate(48000)
            wav.writeframes(samples)

    def test_identical_pcm_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, b = Path(tmp) / "a.wav", Path(tmp) / "b.wav"
            samples = bytes(range(32))
            self._write_wav(a, samples, 8)
            self._write_wav(b, samples, 8)
            result = subprocess.run(
                [sys.executable, str(Path(__file__).parent / "compare_pcm_captures.py"),
                 str(a), str(b)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('"result": "PASS"', result.stdout)

    def test_sample_difference_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, b = Path(tmp) / "a.wav", Path(tmp) / "b.wav"
            self._write_wav(a, bytes(range(32)), 8)
            changed = bytearray(range(32))
            changed[-1] ^= 1
            self._write_wav(b, bytes(changed), 8)
            result = subprocess.run(
                [sys.executable, str(Path(__file__).parent / "compare_pcm_captures.py"),
                 str(a), str(b)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn('"byte_identical": false', result.stdout)


if __name__ == "__main__":
    unittest.main()
