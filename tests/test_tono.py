"""A short tone, heard only on this Mac, when a recording really starts and when it stops."""
from __future__ import annotations

import json
import time
import unittest

from helpers import ActaTestCase

START = "afplay /System/Library/Sounds/Glass.aiff"
STOP = "afplay /System/Library/Sounds/Bottle.aiff"


class ToneTest(ActaTestCase):
    def tones(self, wait_for: int = 0) -> list:
        deadline = time.monotonic() + 3
        while len(self.calls("afplay")) < wait_for and time.monotonic() < deadline:
            time.sleep(0.05)
        return self.calls("afplay")

    def test_start_and_stop_play_their_tones(self):
        self.record("Demo")
        self.assertEqual(self.tones(1), [START])

        self.acta("stop")

        self.assertEqual(self.tones(2), [START, STOP])
        log = self.log.read_text().splitlines()
        self.assertLess(log.index(STOP), next(i for i, line in enumerate(log) if line.startswith("whisper-cli")))

    def test_a_failed_start_plays_nothing(self):
        result = self.acta("start", "Demo", FAKE_MIC_FAIL="1")

        self.assertEqual(result.returncode, 3)
        time.sleep(0.3)
        self.assertEqual(self.calls("afplay"), [])

    def test_the_tone_can_be_turned_off(self):
        self.record("Uno", ACTA_TONO="0")
        self.acta("stop", "--descartar", ACTA_TONO="0")
        settings = self.tmp / "home" / ".config" / "acta" / "settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text(json.dumps({"tone": False}))
        self.record("Dos")
        self.acta("stop", "--descartar")

        time.sleep(0.3)
        self.assertEqual(self.calls("afplay"), [])

    def test_ajustes_lists_the_tone(self):
        data = json.loads(self.acta("ajustes", "--json").stdout)

        self.assertEqual(data["ajustes"]["tone"], {"valor": True, "origen": "defecto", "variable": "ACTA_TONO"})


if __name__ == "__main__":
    unittest.main()
