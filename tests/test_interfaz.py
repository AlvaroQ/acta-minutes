"""The interface language (sistema | es | en) of the CLI messages, help and errors."""
from __future__ import annotations

import json
import unittest

from helpers import ActaTestCase

NO_RECORDING_ES = "No hay ninguna grabación en curso."
NO_RECORDING_EN = "There is no recording in progress."


class InterfaceLanguageTest(ActaTestCase):
    def setUp(self):
        super().setUp()
        self.settings = self.tmp / "home" / ".config" / "acta" / "settings.json"

    def unpinned(self):
        """The environment of a user who chose nothing: no ACTA_INTERFAZ, no locale variables."""
        self.env.pop("ACTA_INTERFAZ")

    def write_settings(self, data: dict) -> None:
        self.settings.parent.mkdir(parents=True, exist_ok=True)
        self.settings.write_text(json.dumps(data), encoding="utf-8")

    def row(self, **env: str) -> dict:
        result = self.acta("ajustes", "--json", **env)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)["ajustes"]["interface_language"]

    # (1) default / file / env precedence and the `sistema` resolution

    def test_the_default_is_sistema_and_follows_the_system_language(self):
        self.unpinned()

        self.assertEqual(self.row(), {"valor": "sistema", "origen": "defecto", "variable": "ACTA_INTERFAZ"})
        self.assertEqual(self.acta("status").stdout.strip(), NO_RECORDING_ES)
        self.assertEqual(self.acta("status", LANG="en_US.UTF-8").stdout.strip(), NO_RECORDING_EN)

    def test_sistema_reads_lc_all_then_lc_messages_then_lang(self):
        self.unpinned()
        cases = [
            ({"LANG": "en_GB.UTF-8"}, NO_RECORDING_EN),
            ({"LANG": "es_ES.UTF-8"}, NO_RECORDING_ES),
            ({"LANG": "fr_FR.UTF-8"}, NO_RECORDING_ES),
            ({"LC_MESSAGES": "en_US.UTF-8", "LANG": "es_ES.UTF-8"}, NO_RECORDING_EN),
            ({"LC_MESSAGES": "es_ES.UTF-8", "LANG": "en_US.UTF-8"}, NO_RECORDING_ES),
            ({"LC_ALL": "es_ES.UTF-8", "LC_MESSAGES": "en_US.UTF-8", "LANG": "en_US.UTF-8"}, NO_RECORDING_ES),
            ({"LC_ALL": "en_US.UTF-8", "LANG": "es_ES.UTF-8"}, NO_RECORDING_EN),
            ({"LC_ALL": "", "LANG": "en_US.UTF-8"}, NO_RECORDING_EN),  # empty means unset
        ]
        for env, expected in cases:
            with self.subTest(env=env):
                self.assertEqual(self.acta("status", **env).stdout.strip(), expected)

    def test_the_file_value_wins_over_the_system_language(self):
        self.unpinned()
        self.write_settings({"interface_language": "en"})

        self.assertEqual(self.row(), {"valor": "en", "origen": "fichero", "variable": "ACTA_INTERFAZ"})
        self.assertEqual(self.acta("status", LANG="es_ES.UTF-8").stdout.strip(), NO_RECORDING_EN)

    def test_the_environment_wins_over_the_file(self):
        self.write_settings({"interface_language": "en"})

        self.assertEqual(self.acta("status", ACTA_INTERFAZ="es").stdout.strip(), NO_RECORDING_ES)
        self.assertEqual(self.row(ACTA_INTERFAZ="es")["origen"], "entorno")

    def test_poner_saves_the_setting_and_rejects_other_values(self):
        saved = self.acta("ajustes", "--poner", "interface_language=en")
        self.assertEqual(saved.returncode, 0, saved.stderr)
        self.assertEqual(json.loads(self.settings.read_text())["interface_language"], "en")

        refused = self.acta("ajustes", "--poner", "interface_language=fr")
        self.assertEqual(refused.returncode, 1)
        self.assertEqual(refused.stderr.strip(), "'interface_language' debe ser sistema, es o en.")

    def test_an_invalid_environment_value_warns_and_falls_back_to_sistema(self):
        result = self.acta("status", ACTA_INTERFAZ="fr", LANG="en_US.UTF-8")

        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout.strip(), NO_RECORDING_EN)
        self.assertIn("ACTA_INTERFAZ must be sistema, es or en", result.stderr)

    def test_an_invalid_file_value_warns_and_falls_back_to_sistema(self):
        self.unpinned()
        self.write_settings({"interface_language": "fr"})

        result = self.acta("status")

        self.assertEqual(result.stdout.strip(), NO_RECORDING_ES)
        self.assertIn("'interface_language' debe ser sistema, es o en", result.stderr)

    # (2) English for a representative set of commands

    def test_help_and_subcommand_help_in_english(self):
        top = self.acta("--help", ACTA_INTERFAZ="en")
        self.assertEqual(top.returncode, 0)
        self.assertIn("Records a meeting", top.stdout)
        self.assertIn("Exit codes: 0 success", top.stdout)
        self.assertIn("ACTA_INTERFAZ        interface language: sistema, es or en", top.stdout)
        self.assertNotIn("Graba una reunión", top.stdout)

        start = self.acta("start", "--help", ACTA_INTERFAZ="en")
        self.assertIn("subject of the meeting", start.stdout)
        self.assertIn("sensitive meeting: send nothing to Claude", start.stdout)
        # Command and option names never change.
        for name in ("--solo-local", "--fuente", "--hablado", "--idioma-acta"):
            self.assertIn(name, start.stdout)

    def test_spanish_help_lists_the_new_variable(self):
        top = self.acta("--help")

        self.assertIn("Graba una reunión", top.stdout)
        self.assertIn("ACTA_INTERFAZ        idioma de la interfaz: sistema, es o en (por defecto sistema)", top.stdout)

    def test_status_without_a_recording_and_while_recording_in_english(self):
        self.assertEqual(self.acta("status", ACTA_INTERFAZ="en").stdout.strip(), NO_RECORDING_EN)

        self.record("Demo", ACTA_INTERFAZ="en")
        status = self.acta("status", ACTA_INTERFAZ="en").stdout
        self.assertIn("Recording «Demo» since", status)
        self.assertIn("me (microphone): active", status)
        self.assertIn("others (Teams): active", status)

    def test_a_refusal_is_an_english_error_with_the_same_exit_code(self):
        result = self.acta("borrar", "/nonexistent", ACTA_INTERFAZ="en")

        self.assertEqual(result.returncode, 1)
        self.assertEqual(
            result.stderr.strip(), f"/nonexistent is not inside {self.actas}: it is not moved to the Trash."
        )

    def test_renombrar_with_an_empty_name_in_english(self):
        folder = self.record("Demo")
        self.acta("stop", "--descartar")
        self.actas.mkdir(exist_ok=True)
        folder.mkdir(exist_ok=True)
        (folder / "sesion.json").write_text(json.dumps({"asunto": "Demo", "inicio": "2026-01-01T10:00:00"}))

        result = self.acta("renombrar", str(folder), "  ", ACTA_INTERFAZ="en")

        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr.strip(), "The name cannot be empty.")

    def test_ajustes_text_in_english(self):
        result = self.acta("ajustes", ACTA_INTERFAZ="en", ACTA_TONO="0")

        self.assertIn("Settings (", result.stdout)
        self.assertIn("interface_language    en (variable ACTA_INTERFAZ)", result.stdout)
        self.assertIn("tone                  no (variable ACTA_TONO)", result.stdout)
        self.assertIn("microphone            default (default)", result.stdout)

        saved = self.acta("ajustes", "--poner", "tone=si", ACTA_INTERFAZ="en")
        self.assertIn("Saved tone = yes in ", saved.stdout)

    def test_pendientes_and_sesiones_in_english(self):
        self.assertEqual(self.acta("pendientes", ACTA_INTERFAZ="en").stdout.strip(), "There are no sessions to finish.")
        self.assertEqual(self.acta("sesiones", ACTA_INTERFAZ="en").stdout.strip(), "There are no sessions.")

        folder = self.record("Demo")
        self.acta("stop", "--descartar")
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "sesion.json").write_text(json.dumps({"asunto": "Demo", "inicio": "2026-01-01T10:00:00"}))
        line = self.acta("pendientes", ACTA_INTERFAZ="en").stdout.strip()
        self.assertEqual(line, f"{folder.name}  «Demo»  not transcribed")
        self.assertEqual(self.acta("pendientes").stdout.strip(), f"{folder.name}  «Demo»  sin transcribir")

    def test_fuentes_text_is_translated_but_its_json_is_not(self):
        text = self.acta("fuentes", ACTA_INTERFAZ="en").stdout
        self.assertIn("Microphone only", text)
        self.assertIn("Whole system", text)

        data = json.loads(self.acta("fuentes", "--json", ACTA_INTERFAZ="en").stdout)
        names = {item["id"]: item["nombre"] for item in data["fuentes"]}
        self.assertEqual(names["microfono"], "Solo micrófono")
        self.assertEqual(names["sistema"], "Todo el sistema")

    def test_json_output_is_identical_in_both_languages(self):
        for command in (("status", "--json"), ("sesiones", "--json"), ("pendientes", "--json")):
            with self.subTest(command=command):
                self.assertEqual(self.acta(*command, ACTA_INTERFAZ="en").stdout,
                                 self.acta(*command, ACTA_INTERFAZ="es").stdout)

    # (4) Spanish stays as it was

    def test_spanish_output_of_the_touched_commands_is_unchanged(self):
        self.assertEqual(self.acta("status").stdout, NO_RECORDING_ES + "\n")
        self.assertEqual(self.acta("pendientes").stdout, "No hay sesiones por terminar.\n")
        refused = self.acta("borrar", "/nonexistent")
        self.assertEqual(refused.stderr, f"/nonexistent no está dentro de {self.actas}: no se mueve a la Papelera.\n")
        self.assertEqual(refused.returncode, 1)
        ajustes = self.acta("ajustes").stdout
        self.assertTrue(ajustes.startswith("Ajustes ("))
        self.assertIn("  tone                  sí (por defecto)\n", ajustes)


if __name__ == "__main__":
    unittest.main()
