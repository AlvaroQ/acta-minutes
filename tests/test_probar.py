from __future__ import annotations

import subprocess
import unittest

from helpers import ActaTestCase


class ProbarTest(ActaTestCase):
    def setUp(self):
        super().setUp()
        self.env["ACTA_PROBAR_S"] = "0.3"

    def leftover_recorders(self) -> str:
        return subprocess.run(
            ["pgrep", "-fl", str(self.bin)], capture_output=True, text=True
        ).stdout

    def test_probar_checks_both_tracks_and_tools_without_leaving_anything(self):
        result = self.acta("probar")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Micrófono (yo): con señal", result.stdout)
        self.assertIn("Audio de Teams (otros): con señal", result.stdout)
        self.assertIn("Modelo: ggml-large-v3-turbo.bin", result.stdout)
        self.assertIn("Todo listo", result.stdout)
        self.assertEqual(len(self.calls("acta-mic")), 1)
        self.assertEqual(len(self.calls("audiotee")), 1)
        self.assertFalse(self.actas.exists() and any(self.actas.iterdir()))
        self.assertEqual(self.leftover_recorders(), "")
        self.assertEqual(self.calls("whisper-cli") + self.calls("claude"), [])

    def test_silent_microphone_fails_the_check(self):
        result = self.acta("probar", FAKE_MIC_SILENT="1")

        self.assertEqual(result.returncode, 3)
        self.assertIn("Micrófono (yo): EN SILENCIO", result.stdout)
        self.assertNotIn("Todo listo", result.stdout)

    def test_silent_teams_audio_is_only_a_note(self):
        result = self.acta("probar", FAKE_TAP_SILENT="1")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Audio de Teams (otros): en silencio", result.stdout)

    def test_teams_fallback_is_reported(self):
        result = self.acta("probar", ACTA_TAP="teams", ACTA_TEAMS_PIDS="")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("todo el audio del sistema", result.stdout)

    def test_missing_model_fails_the_check(self):
        result = self.acta("probar", ACTA_MODEL="no-existe.bin")

        self.assertEqual(result.returncode, 4)
        self.assertIn(f"{self.models}/no-existe.bin", result.stdout)

    def test_recorder_failure_is_reported_and_cleaned_up(self):
        result = self.acta("probar", FAKE_MIC_FAIL="1")

        self.assertEqual(result.returncode, 3)
        self.assertIn("mic boom", result.stderr)
        self.assertEqual(self.leftover_recorders(), "")

    def test_recorder_failure_waits_for_the_other_recorder_to_exit(self):
        result = self.acta("probar", FAKE_MIC_FAIL="1", FAKE_TAP_SLOW_EXIT="1")

        self.assertEqual(result.returncode, 3)
        self.assertEqual(self.leftover_recorders(), "")

    def test_probar_refuses_while_recording(self):
        self.record("Demo")

        result = self.acta("probar")

        self.assertEqual(result.returncode, 1)
        self.assertIn("grabación en curso", result.stderr)


if __name__ == "__main__":
    unittest.main()
