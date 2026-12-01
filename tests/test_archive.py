"""reunion.m4a: the treated mono archive, kept forever once the WAVs are gone."""
from __future__ import annotations

import datetime
import json
import unittest

from helpers import ActaTestCase

WAVS = ("yo.wav", "otros.wav", "reunion.wav")
CHAIN = (
    "[0:a]highpass=f=80,afftdn=nr=12:nf=-65,volume=10dB[y];[1:a]highpass=f=80[o];"
    "[y][o]amix=inputs=2:normalize=0,alimiter=limit=0.9"
)


def meta(folder):
    return json.loads((folder / "sesion.json").read_text())


def set_meta(folder, **changes):
    data = meta(folder)
    data.update(changes)
    (folder / "sesion.json").write_text(json.dumps(data))


def days_ago(days):
    return (datetime.datetime.now() - datetime.timedelta(days=days)).isoformat()


class ArchiveBuildTest(ActaTestCase):
    def test_stop_builds_the_m4a_after_the_transcript_and_before_claude(self):
        folder = self.record("Demo")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((folder / "reunion.m4a").exists())
        self.assertFalse(list(folder.glob("*.tmp.m4a")))
        lines = self.log.read_text().splitlines()
        build = [i for i, line in enumerate(lines) if line.startswith("ffmpeg") and CHAIN in line]
        self.assertEqual(len(build), 1, lines)
        self.assertIn(f"-i {folder}/yo.wav -i {folder}/otros.wav", lines[build[0]])
        self.assertIn("-ac 1 -c:a aac -b:a 48k", lines[build[0]])
        whisper = next(i for i, line in enumerate(lines) if line.startswith("whisper-cli"))
        claude = next(i for i, line in enumerate(lines) if line.startswith("claude"))
        self.assertLess(whisper, build[0])
        self.assertLess(build[0], claude)

    def test_procesar_builds_a_missing_m4a_without_redoing_transcript_or_minutes(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_FFMPEG_M4A_FAIL="1")  # the WAVs stay until the m4a exists
        self.log.write_text("")

        result = self.acta("procesar")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((folder / "reunion.m4a").exists())
        self.assertEqual(self.calls("whisper-cli"), [])
        self.assertEqual(self.calls("claude"), [])

    def test_a_failed_m4a_only_warns_and_the_minutes_are_still_written(self):
        folder = self.record("Demo")

        result = self.acta("stop", FAKE_FFMPEG_M4A_FAIL="1")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("reunion.m4a", result.stderr)
        self.assertIn("acta procesar", result.stderr)
        self.assertTrue((folder / "acta.md").exists())
        self.assertFalse((folder / "reunion.m4a").exists())
        self.assertFalse(list(folder.glob("*.tmp.m4a")))


if __name__ == "__main__":
    unittest.main()
