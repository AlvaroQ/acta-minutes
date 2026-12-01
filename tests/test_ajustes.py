from __future__ import annotations

import datetime
import json
import unittest

from helpers import ActaTestCase


class AjustesTest(ActaTestCase):
    def setUp(self):
        super().setUp()
        self.settings = self.tmp / "home" / ".config" / "acta" / "ajustes.json"

    def write_settings(self, data) -> None:
        self.settings.parent.mkdir(parents=True, exist_ok=True)
        text = data if isinstance(data, str) else json.dumps(data)
        self.settings.write_text(text)

    def effective(self, **env: str) -> dict:
        result = self.acta("ajustes", "--json", **env)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_without_a_file_every_setting_comes_from_the_defaults(self):
        data = self.effective()

        self.assertEqual(data["fichero"], str(self.settings))
        self.assertIsNone(data["error"])
        values = {key: item["valor"] for key, item in data["ajustes"].items()}
        self.assertEqual(
            values,
            {
                "fuente": "sistema",
                "microfono": "default",
                "modelo_claude": "opus",
                "tono": True,
                "idioma_hablado": "es",
                "idioma_acta": "es",
                "idioma_interfaz": "es",  # pinned by the test helper
            },
        )
        # ACTA_TAP=sistema comes from the test environment; the rest are defaults.
        self.assertEqual(data["ajustes"]["fuente"]["origen"], "entorno")
        self.assertEqual(data["ajustes"]["microfono"]["origen"], "defecto")
        self.assertEqual(data["ajustes"]["microfono"]["variable"], "ACTA_MIC")

    def test_file_values_are_used_by_the_commands(self):
        self.write_settings({"microfono": "Anker PowerConf"})

        self.record("Demo")

        self.assertEqual(self.calls("acta-mic"), ["acta-mic --device Anker PowerConf"])
        self.assertEqual(self.effective()["ajustes"]["microfono"]["origen"], "fichero")

    def test_environment_wins_over_the_file(self):
        self.write_settings({"microfono": "Anker PowerConf", "modelo_claude": "sonnet"})

        data = self.effective(ACTA_MIC="Jabra")

        self.assertEqual(data["ajustes"]["microfono"], {"valor": "Jabra", "origen": "entorno", "variable": "ACTA_MIC"})
        self.assertEqual(data["ajustes"]["modelo_claude"]["valor"], "sonnet")
        self.assertEqual(data["ajustes"]["modelo_claude"]["origen"], "fichero")

    def test_broken_file_is_an_error_for_ajustes_and_a_warning_elsewhere(self):
        self.write_settings("{")

        shown = self.acta("ajustes")
        status = self.acta("status")

        self.assertEqual(shown.returncode, 1)
        self.assertIn(str(self.settings), shown.stderr)
        self.assertNotIn("Traceback", shown.stderr)
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertIn("ajustes.json", status.stderr)
        self.assertIn("No hay ninguna grabación en curso", status.stdout)

    def test_broken_file_never_blocks_stopping_a_recording(self):
        folder = self.record("Demo")
        self.write_settings("no es json")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((folder / "acta.md").exists())

    def test_unknown_key_and_wrong_type_are_reported_and_ignored(self):
        self.write_settings({"microfno": "x", "tono": "tres", "modelo_claude": "sonnet"})

        shown = self.acta("ajustes", "--json")

        self.assertEqual(shown.returncode, 1)
        data = json.loads(shown.stdout)
        self.assertIn("microfno", data["error"])
        self.assertIn("tono", data["error"])
        self.assertEqual(data["ajustes"]["tono"]["valor"], True)
        self.assertEqual(data["ajustes"]["modelo_claude"]["valor"], "sonnet")

    def test_poner_writes_one_key_and_keeps_the_rest(self):
        self.write_settings({"microfono": "Anker"})

        result = self.acta("ajustes", "--poner", "modelo_claude=sonnet")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.settings.read_text()), {"microfono": "Anker", "modelo_claude": "sonnet"})

    def test_poner_creates_the_file_and_parses_booleans(self):
        result = self.acta("ajustes", "--poner", "tono=no")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.settings.read_text()), {"tono": False})

    def test_poner_refuses_invalid_values_without_touching_the_file(self):
        self.write_settings({"microfono": "Anker"})
        before = self.settings.read_text()

        bad_value = self.acta("ajustes", "--poner", "tono=quizas")
        bad_key = self.acta("ajustes", "--poner", "volumen=3")
        bad_form = self.acta("ajustes", "--poner", "tono")

        for result in (bad_value, bad_key, bad_form):
            self.assertEqual(result.returncode, 1, result.stdout)
            self.assertNotIn("Traceback", result.stderr)
        self.assertIn("tono", bad_value.stderr)
        self.assertEqual(self.settings.read_text(), before)

    def test_plain_output_lists_value_and_origin(self):
        result = self.acta("ajustes")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("microfono", result.stdout)
        self.assertIn("default (por defecto)", result.stdout)


if __name__ == "__main__":
    unittest.main()
