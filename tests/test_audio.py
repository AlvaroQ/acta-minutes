"""No validation: the WAVs go by themselves once the result and reunion.m4a exist."""
from __future__ import annotations

import datetime
import json
import unittest

from helpers import ActaTestCase

WAVS = ("yo.wav", "otros.wav", "reunion.wav")
KEPT = ("acta.md", "transcripcion.txt", "transcripcion.srt", "reunion.m4a")


def meta(folder):
    return json.loads((folder / "sesion.json").read_text())


class AutomaticCleanupTest(ActaTestCase):
    def present(self, folder, names):
        return [(folder / name).exists() for name in names]

    def test_stop_deletes_the_wavs_once_acta_and_m4a_exist(self):
        folder = self.record("Demo")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.present(folder, WAVS), [False] * 3)
        self.assertEqual(self.present(folder, KEPT), [True] * 4)
        self.assertNotIn("validar", result.stdout + result.stderr)
        self.assertNotIn("validada", meta(folder))

    def test_solo_local_needs_only_the_transcript(self):
        folder = self.record("Demo", "--solo-local")

        self.acta("stop")

        self.assertEqual(self.present(folder, WAVS), [False] * 3)
        self.assertTrue((folder / "transcripcion.txt").exists())

    def test_without_m4a_the_wavs_stay(self):
        folder = self.record("Demo")

        self.acta("stop", FAKE_FFMPEG_M4A_FAIL="1")

        self.assertEqual(self.present(folder, WAVS), [True] * 3)

    def test_without_acta_the_wavs_stay_until_procesar_finishes(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        self.assertEqual(self.present(folder, WAVS), [True] * 3)

        result = self.acta("procesar")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.present(folder, WAVS), [False] * 3)
        self.assertTrue((folder / "acta.md").exists())

    def test_procesar_cleans_an_older_finished_session(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_FFMPEG_M4A_FAIL="1")  # finished acta, WAVs left, no m4a
        self.log.write_text("")

        result = self.acta("procesar", str(folder))

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((folder / "reunion.m4a").exists())
        self.assertEqual(self.present(folder, WAVS), [False] * 3)
        self.assertEqual(self.calls("claude"), [])

    def test_an_empty_acta_or_m4a_does_not_count(self):
        for empty in ("acta.md", "reunion.m4a"):
            folder = self.record(f"Vacio{empty[0]}")
            self.acta("stop", FAKE_FFMPEG_M4A_FAIL="1")  # WAVs stay, no m4a yet
            if empty == "acta.md":
                (folder / "acta.md").write_text("")
            else:
                (folder / "reunion.m4a").write_bytes(b"")

            self.acta("procesar", str(folder), FAKE_FFMPEG_M4A_FAIL="1")

            self.assertEqual(self.present(folder, WAVS), [True] * 3, empty)

    def test_the_m4a_is_kept_forever(self):
        folder = self.record("Demo")
        self.acta("stop")
        data = meta(folder)
        past = (datetime.datetime.now() - datetime.timedelta(days=400)).isoformat()
        data.update(validada=True, validada_el=past, audio_hasta=past)  # an old validated session
        (folder / "sesion.json").write_text(json.dumps(data))

        for command in (("sesiones",), ("pendientes",), ("start", "Otra")):
            self.acta(*command)

        self.assertTrue((folder / "reunion.m4a").exists())


class NoValidationTest(ActaTestCase):
    def test_validar_no_longer_exists(self):
        result = self.acta("validar")

        self.assertEqual(result.returncode, 2)
        self.assertNotIn("validar", self.acta("--help").stdout)

    def test_analizar_no_longer_exists(self):
        folder = self.record("Demo")

        result = self.acta("analizar", str(folder), "--triaje")

        self.assertEqual(result.returncode, 2)
        self.assertNotIn("analizar", self.acta("--help").stdout)
        self.assertFalse((folder / "analisis").exists())

    def test_pendientes_lists_only_half_processed_sessions(self):
        done = self.record("Hecha")
        self.acta("stop")
        failed = self.record("Incompleta")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        local = self.record("Local", "--solo-local")
        self.acta("stop")

        listed = json.loads(self.acta("pendientes", "--json").stdout)

        self.assertEqual([entry["carpeta"] for entry in listed], [str(failed)])
        self.assertTrue(done.exists() and local.exists())
        self.assertNotIn("validar", self.acta("pendientes").stdout)

    def test_start_says_no_notice_and_ignores_acta_audio_dias(self):
        result = self.acta("start", "Demo", ACTA_AUDIO_DIAS="abc")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("aviso", (result.stdout + result.stderr).lower())
        self.assertIn("Para terminar: acta stop", result.stdout)

    def test_a_legacy_audio_dias_setting_is_ignored_quietly(self):
        settings = self.tmp / "home" / ".config" / "acta" / "settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text(json.dumps({"audio_dias": 7, "analisis_n": 4, "analisis_simultaneos": 2,
                                        "analisis_web": False, "tone": False}))

        result = self.acta("ajustes", "--json")
        status = self.acta("status")

        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertIsNone(data["error"])
        for legacy in ("audio_dias", "analisis_n", "analisis_simultaneos", "analisis_web"):
            self.assertNotIn(legacy, data["ajustes"])
        self.assertEqual(data["ajustes"]["tone"]["valor"], False)
        self.assertNotIn("Aviso", status.stderr)


if __name__ == "__main__":
    unittest.main()
