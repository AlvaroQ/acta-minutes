"""Machine-readable output used by the menu bar app: `status --json` and `pendientes`."""
from __future__ import annotations

import json
import unittest

from helpers import ActaTestCase


class StatusJsonTest(ActaTestCase):
    def test_status_json_without_recording(self):
        result = self.acta("status", "--json")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {"grabando": False})

    def test_status_json_while_recording_reports_tracks_and_levels(self):
        folder = self.record("Demo", "--solo-local")
        self.wait_for(folder / "yo.pcm")
        self.wait_for(folder / "otros.pcm")

        result = self.acta("status", "--json")

        self.assertEqual(result.returncode, 0, result.stderr)
        state = json.loads(result.stdout)
        self.assertTrue(state["grabando"])
        self.assertEqual(state["asunto"], "Demo")
        self.assertEqual(state["carpeta"], str(folder))
        self.assertTrue(state["solo_local"])
        self.assertRegex(state["inicio"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}")
        for track in ("yo", "otros"):
            self.assertTrue(state["pistas"][track]["activo"])
            self.assertGreater(state["pistas"][track]["nivel"], 0)

    def test_status_json_reports_a_silent_track_as_level_zero(self):
        folder = self.record("Demo", FAKE_MIC_SILENT="1")
        self.wait_for(folder / "yo.pcm")

        state = json.loads(self.acta("status", "--json").stdout)

        self.assertEqual(state["pistas"]["yo"]["nivel"], 0)

    def test_status_text_output_is_unchanged(self):
        self.assertEqual(self.acta("status").stdout, "No hay ninguna grabación en curso.\n")
        self.record("Demo")
        result = self.acta("status")
        self.assertEqual(result.returncode, 0)
        self.assertIn("Grabando «Demo» desde", result.stdout)
        self.assertIn("  yo (micrófono): activo", result.stdout)

    def test_status_json_with_corrupt_state_keeps_exit_code(self):
        self.actas.mkdir(parents=True)
        (self.actas / ".sesion-activa.json").write_text("{no json")

        result = self.acta("status", "--json")

        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")


class PendientesTest(ActaTestCase):
    def test_pendientes_json_lists_half_processed_sessions_newest_first(self):
        first = self.record("Primera")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        second = self.record("Segunda", "--solo-local")
        self.acta("stop", FAKE_WHISPER_FAIL="1")
        finished = self.record("Hecha")
        self.acta("stop")

        result = self.acta("pendientes", "--json")

        self.assertEqual(result.returncode, 0, result.stderr)
        sessions = json.loads(result.stdout)
        self.assertEqual([s["carpeta"] for s in sessions], [str(second), str(first)])
        self.assertTrue(finished.exists())
        self.assertEqual(sessions[0]["asunto"], "Segunda")
        self.assertTrue(sessions[0]["solo_local"])
        self.assertFalse(sessions[0]["transcripcion"])
        self.assertFalse(sessions[0]["grabando"])
        self.assertTrue(sessions[1]["transcripcion"])
        self.assertFalse(sessions[1]["acta"])
        self.assertIn("fin", sessions[1])

    def test_pendientes_marks_the_live_recording(self):
        folder = self.record("Demo")

        sessions = json.loads(self.acta("pendientes", "--json").stdout)

        self.assertEqual(len(sessions), 1)
        self.assertEqual(sessions[0]["carpeta"], str(folder))
        self.assertTrue(sessions[0]["grabando"])
        self.assertFalse(sessions[0]["transcripcion"])

    def test_pendientes_marks_a_failed_transcription(self):
        self.record("Demo")
        self.acta("stop", FAKE_WHISPER_FAIL="1")

        session = json.loads(self.acta("pendientes", "--json").stdout)[0]

        self.assertFalse(session["transcripcion"])
        self.assertFalse(session["acta"])

    def test_pendientes_without_sessions(self):
        self.assertEqual(json.loads(self.acta("pendientes", "--json").stdout), [])
        result = self.acta("pendientes")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "No hay sesiones por terminar.\n")

    def test_pendientes_text_lists_folder_subject_and_state(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")

        result = self.acta("pendientes")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(folder.name, result.stdout)
        self.assertIn("«Demo»", result.stdout)
        self.assertIn("transcrita, falta el acta", result.stdout)

    def test_pendientes_skips_folders_with_corrupt_metadata(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        broken = self.actas / "rota"
        broken.mkdir()
        (broken / "sesion.json").write_text("{no json")

        sessions = json.loads(self.acta("pendientes", "--json").stdout)

        self.assertEqual([s["carpeta"] for s in sessions], [str(folder)])

    def test_pendientes_tolerates_null_or_non_string_fields(self):
        folder = self.actas / "rara"
        folder.mkdir(parents=True)
        (folder / "sesion.json").write_text('{"asunto": 5, "inicio": null}')

        result = self.acta("pendientes", "--json")

        self.assertEqual(result.returncode, 0, result.stderr)
        session = json.loads(result.stdout)[0]
        self.assertEqual((session["asunto"], session["inicio"]), ("5", ""))


if __name__ == "__main__":
    unittest.main()
