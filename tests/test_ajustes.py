from __future__ import annotations

import datetime
import json
import unittest

from helpers import REPO, ActaTestCase


class AjustesTest(ActaTestCase):
    def setUp(self):
        super().setUp()
        self.settings = self.tmp / "home" / ".config" / "acta" / "settings.json"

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
                "source": "sistema",
                "microphone": "default",
                "claude_model": "opus",
                "tone": True,
                "spoken_language": "es",
                "minutes_language": "es",
                "interface_language": "es",  # pinned by the test helper
                "prompt": "",  # empty: the bundled prompt-acta.md / prompt-acta.en.md
            },
        )
        # ACTA_TAP=sistema comes from the test environment; the rest are defaults.
        self.assertEqual(data["ajustes"]["source"]["origen"], "entorno")
        self.assertEqual(data["ajustes"]["microphone"]["origen"], "defecto")
        self.assertEqual(data["ajustes"]["microphone"]["variable"], "ACTA_MIC")

    def test_file_values_are_used_by_the_commands(self):
        self.write_settings({"microphone": "Anker PowerConf"})

        self.record("Demo")

        self.assertEqual(self.calls("acta-mic"), ["acta-mic --device Anker PowerConf"])
        self.assertEqual(self.effective()["ajustes"]["microphone"]["origen"], "fichero")

    def test_environment_wins_over_the_file(self):
        self.write_settings({"microphone": "Anker PowerConf", "claude_model": "sonnet"})

        data = self.effective(ACTA_MIC="Jabra")

        self.assertEqual(data["ajustes"]["microphone"], {"valor": "Jabra", "origen": "entorno", "variable": "ACTA_MIC"})
        self.assertEqual(data["ajustes"]["claude_model"]["valor"], "sonnet")
        self.assertEqual(data["ajustes"]["claude_model"]["origen"], "fichero")

    def test_broken_file_is_an_error_for_ajustes_and_a_warning_elsewhere(self):
        self.write_settings("{")

        shown = self.acta("ajustes")
        status = self.acta("status")

        self.assertEqual(shown.returncode, 1)
        self.assertIn(str(self.settings), shown.stderr)
        self.assertNotIn("Traceback", shown.stderr)
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertIn("settings.json", status.stderr)
        self.assertIn("No hay ninguna grabación en curso", status.stdout)

    def test_broken_file_never_blocks_stopping_a_recording(self):
        folder = self.record("Demo")
        self.write_settings("no es json")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((folder / "acta.md").exists())

    def test_unknown_key_and_wrong_type_are_reported_and_ignored(self):
        self.write_settings({"microfno": "x", "tone": "tres", "claude_model": "sonnet"})

        shown = self.acta("ajustes", "--json")

        self.assertEqual(shown.returncode, 1)
        data = json.loads(shown.stdout)
        self.assertIn("microfno", data["error"])
        self.assertIn("tone", data["error"])
        self.assertEqual(data["ajustes"]["tone"]["valor"], True)
        self.assertEqual(data["ajustes"]["claude_model"]["valor"], "sonnet")

    def test_poner_writes_one_key_and_keeps_the_rest(self):
        self.write_settings({"microphone": "Anker"})

        result = self.acta("ajustes", "--poner", "claude_model=sonnet")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.settings.read_text()), {"microphone": "Anker", "claude_model": "sonnet"})

    def test_poner_creates_the_file_and_parses_booleans(self):
        result = self.acta("ajustes", "--poner", "tone=no")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.settings.read_text()), {"tone": False})

    def test_poner_refuses_invalid_values_without_touching_the_file(self):
        self.write_settings({"microphone": "Anker"})
        before = self.settings.read_text()

        bad_value = self.acta("ajustes", "--poner", "tone=quizas")
        bad_key = self.acta("ajustes", "--poner", "volumen=3")
        bad_form = self.acta("ajustes", "--poner", "tono")

        for result in (bad_value, bad_key, bad_form):
            self.assertEqual(result.returncode, 1, result.stdout)
            self.assertNotIn("Traceback", result.stderr)
        self.assertIn("tone", bad_value.stderr)
        self.assertEqual(self.settings.read_text(), before)

    def test_plain_output_lists_value_and_origin(self):
        result = self.acta("ajustes")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("microphone", result.stdout)
        self.assertIn("default (por defecto)", result.stdout)

    def test_prompt_saves_the_chosen_file_and_the_minutes_use_it(self):
        custom = self.tmp / "my-prompt.md"
        custom.write_text("Write three bullet points.\n", encoding="utf-8")

        saved = self.acta("ajustes", "--poner", f"prompt={custom}")
        folder = self.record("Demo")
        stopped = self.acta("stop")

        self.assertEqual(saved.returncode, 0, saved.stderr)
        self.assertEqual(json.loads(self.settings.read_text()), {"prompt": str(custom)})
        self.assertEqual(self.effective()["ajustes"]["prompt"],
                         {"valor": str(custom), "origen": "fichero", "variable": "ACTA_PROMPT"})
        self.assertEqual(stopped.returncode, 0, stopped.stderr)
        stdin = (self.fake_dir / "claude.stdin").read_text()
        transcript = (folder / "transcripcion.txt").read_text()
        self.assertEqual(stdin, f"<transcripcion>\n{transcript}</transcripcion>\n\nWrite three bullet points.\n")

    def test_an_empty_prompt_goes_back_to_the_bundled_one(self):
        custom = self.tmp / "my-prompt.md"
        custom.write_text("Write three bullet points.\n", encoding="utf-8")
        self.write_settings({"microphone": "Anker", "prompt": str(custom)})

        result = self.acta("ajustes", "--poner", "prompt=")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.settings.read_text()), {"microphone": "Anker"})
        self.assertEqual(self.effective()["ajustes"]["prompt"]["origen"], "defecto")

    def test_prompt_refuses_a_missing_file_without_touching_the_settings(self):
        self.write_settings({"microphone": "Anker"})
        before = self.settings.read_text()
        missing = self.tmp / "no-such-prompt.md"

        result = self.acta("ajustes", "--poner", f"prompt={missing}")

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"'prompt' no es un fichero ({missing})", result.stderr)
        self.assertEqual(self.settings.read_text(), before)

    def test_acta_prompt_wins_over_the_saved_prompt(self):
        saved, chosen = self.tmp / "saved.md", self.tmp / "chosen.md"
        saved.write_text("Saved rules.\n", encoding="utf-8")
        chosen.write_text("Environment rules.\n", encoding="utf-8")
        self.write_settings({"prompt": str(saved)})
        self.record("Demo")

        result = self.acta("stop", ACTA_PROMPT=str(chosen))

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.fake_dir / "claude.stdin").read_text().endswith("\n\nEnvironment rules.\n"))
        self.assertEqual(self.effective(ACTA_PROMPT=str(chosen))["ajustes"]["prompt"]["origen"], "entorno")

    def test_an_older_ajustes_json_is_renamed_to_settings_json_and_kept(self):
        older = self.settings.with_name("ajustes.json")
        older.parent.mkdir(parents=True)
        older.write_text(json.dumps({"microphone": "Anker"}))

        data = self.effective()

        self.assertEqual(data["fichero"], str(self.settings))
        self.assertEqual(data["ajustes"]["microphone"], {"valor": "Anker", "origen": "fichero", "variable": "ACTA_MIC"})
        self.assertEqual(json.loads(self.settings.read_text()), {"microphone": "Anker"})
        self.assertFalse(older.exists())

    def test_settings_json_wins_and_an_older_ajustes_json_is_left_alone(self):
        older = self.settings.with_name("ajustes.json")
        self.write_settings({"microphone": "Jabra"})
        older.write_text(json.dumps({"microphone": "Anker"}))

        data = self.effective()

        self.assertEqual(data["ajustes"]["microphone"]["valor"], "Jabra")
        self.assertEqual(json.loads(older.read_text()), {"microphone": "Anker"})

    def test_the_older_spanish_keys_are_still_read(self):
        self.write_settings({"microfono": "Anker", "tono": False, "idioma_acta": "en"})

        data = self.effective()

        self.assertIsNone(data["error"])
        self.assertEqual(data["ajustes"]["microphone"]["valor"], "Anker")
        self.assertEqual(data["ajustes"]["tone"], {"valor": False, "origen": "fichero", "variable": "ACTA_TONO"})
        self.assertEqual(data["ajustes"]["minutes_language"]["valor"], "en")

    def test_saving_a_setting_writes_the_english_key_and_drops_the_older_one(self):
        self.write_settings({"microfono": "Anker", "tono": False})

        renamed = self.acta("ajustes", "--poner", "microphone=Jabra")
        older_name = self.acta("ajustes", "--poner", "tono=sí")

        self.assertEqual(renamed.returncode, 0, renamed.stderr)
        self.assertEqual(older_name.returncode, 0, older_name.stderr)
        self.assertIn("Guardado tone = sí", older_name.stdout)
        self.assertEqual(json.loads(self.settings.read_text()), {"microphone": "Jabra", "tone": True})

    def test_saving_any_setting_renames_every_older_key_at_once(self):
        self.write_settings({"microfono": "Anker", "idioma_acta": "en", "fuente": "microfono", "audio_dias": 30})

        result = self.acta("ajustes", "--poner", "tone=no")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.settings.read_text()),
                         {"microphone": "Anker", "minutes_language": "en", "source": "microfono",
                          "audio_dias": 30, "tone": False})

    def test_the_english_key_wins_over_the_older_one(self):
        self.write_settings({"microfono": "Anker", "microphone": "Jabra"})

        self.assertEqual(self.effective()["ajustes"]["microphone"]["valor"], "Jabra")

    def managed(self, name: str = "prompt-acta.md"):
        return self.settings.parent / name

    def test_editar_prompt_copies_the_bundled_prompt_once_and_selects_it(self):
        first = self.acta("ajustes", "--editar-prompt")
        self.managed().write_text("My edited rules.\n", encoding="utf-8")
        second = self.acta("ajustes", "--editar-prompt")

        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual(first.stdout, f"{self.managed()}\n")
        self.assertEqual(second.stdout, first.stdout)
        self.assertEqual(self.managed().read_text(), "My edited rules.\n")
        self.assertEqual(json.loads(self.settings.read_text()), {"prompt": str(self.managed())})

    def test_editar_prompt_starts_from_the_bundled_prompt_of_the_minutes_language(self):
        spanish = self.acta("ajustes", "--editar-prompt")
        self.acta("ajustes", "--restablecer-prompt")
        english = self.acta("ajustes", "--editar-prompt", ACTA_IDIOMA_ACTA="en")

        self.assertEqual(spanish.stdout, f"{self.managed()}\n")
        self.assertEqual(english.returncode, 0, english.stderr)
        self.assertEqual(english.stdout, f"{self.managed('prompt-acta.en.md')}\n")
        self.assertEqual(self.managed("prompt-acta.en.md").read_text(), (REPO / "prompt-acta.en.md").read_text())

    def test_editar_prompt_opens_the_file_already_chosen(self):
        chosen = self.tmp / "chosen.md"
        chosen.write_text("Chosen rules.\n", encoding="utf-8")
        self.write_settings({"prompt": str(chosen)})

        result = self.acta("ajustes", "--editar-prompt")

        self.assertEqual(result.stdout, f"{chosen}\n")
        self.assertFalse(self.managed().exists())

    def test_restablecer_prompt_deletes_the_edited_copy_and_goes_back_to_the_factory_prompt(self):
        self.acta("ajustes", "--editar-prompt")
        self.managed().write_text("My edited rules.\n", encoding="utf-8")

        result = self.acta("ajustes", "--restablecer-prompt")
        self.record("Demo")
        self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.managed().exists())
        self.assertEqual(json.loads(self.settings.read_text()), {})
        self.assertTrue((self.fake_dir / "claude.stdin").read_text().endswith((REPO / "prompt-acta.md").read_text()))

    def test_restablecer_prompt_never_deletes_a_file_the_user_chose(self):
        chosen = self.tmp / "chosen.md"
        chosen.write_text("Chosen rules.\n", encoding="utf-8")
        self.write_settings({"microphone": "Anker", "prompt": str(chosen)})

        result = self.acta("ajustes", "--restablecer-prompt")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(chosen.exists())
        self.assertEqual(json.loads(self.settings.read_text()), {"microphone": "Anker"})


if __name__ == "__main__":
    unittest.main()
