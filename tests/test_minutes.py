from __future__ import annotations

import datetime
import json
import os
import re
import unittest

from helpers import REPO, ActaTestCase, minutes_stdin

MESSAGE = "Redacta el acta siguiendo las instrucciones que acompañan a la transcripción."
APPENDIX_HEADING = "\n---\n\n## Anexo: transcripción automática\n"


class MinutesTest(ActaTestCase):
    def test_the_glossary_reaches_claude_outside_the_transcript_and_before_the_rules(self):
        self.actas.mkdir()
        (self.actas / "glosario.txt").write_text("Kubernetes, Terraform\nGrafana\n")
        folder = self.record("Demo")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        transcript = (folder / "transcripcion.txt").read_text()
        stdin = (self.fake_dir / "claude.stdin").read_text()
        self.assertEqual(stdin, minutes_stdin(transcript, glossary="Kubernetes, Terraform Grafana"))
        self.assertNotIn("Kubernetes", stdin.split("</transcripcion>")[0], "the glossary is not part of the transcript")

    def test_stop_sends_template_and_transcript_to_claude_opus(self):
        folder = self.record("Demo")

        result = self.acta("stop", ACTA_ABRIR="1")

        self.assertEqual(result.returncode, 0, result.stderr)
        call = self.calls("claude")[0]
        self.assertTrue(call.startswith("claude -p --model opus "), call)
        self.assertTrue(call.endswith(MESSAGE), call)
        transcript = (folder / "transcripcion.txt").read_text()
        self.assertEqual((self.fake_dir / "claude.stdin").read_text(), minutes_stdin(transcript))
        self.assertEqual((self.fake_dir / "claude.cwd").read_text().strip(), str(folder))
        self.assertIn("\n\nResumen de prueba.\n" + APPENDIX_HEADING, (folder / "acta.md").read_text())
        self.assertEqual(self.calls("open"), [f"open {folder}/acta.md"])

    def test_minutes_start_with_a_header_written_by_the_tool(self):
        self.record("Revisión con cliente")

        self.acta("stop")

        minutes = (self.session_dir("revision-con-cliente") / "acta.md").read_text()
        today = datetime.date.today().isoformat()
        self.assertTrue(minutes.startswith("# Acta · Revisión con cliente\n\n"), minutes)
        self.assertRegex(minutes, re.escape(f"Fecha: {today} · ") + r"\d\d:\d\d-\d\d:\d\d \(1 min\) · Teams")
        self.assertNotIn("Borrador generado por Claude", minutes)
        self.assertRegex(minutes, r"\(1 min\) · Teams\n\nResumen de prueba\.\n")
        self.assertEqual(minutes.count("\n# "), 0, "Claude's own title must be dropped")
        self.assertIn("\n\nResumen de prueba.\n" + APPENDIX_HEADING, minutes)

    def test_claude_call_is_isolated_from_user_tools_and_hooks(self):
        self.record("Demo")

        self.acta("stop")

        call = self.calls("claude")[0]
        for flag in ("--tools", "--strict-mcp-config", "--no-session-persistence", "disableAllHooks"):
            self.assertIn(flag, call)

    def test_solo_local_on_start_sends_nothing_to_claude(self):
        folder = self.record("Demo", "--solo-local")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("claude"), [])
        self.assertFalse((folder / "acta.md").exists())
        self.assertTrue((folder / "transcripcion.txt").exists())
        self.assertIn("solo local", result.stdout)

    def test_solo_local_on_stop_sends_nothing_and_sticks_to_the_session(self):
        folder = self.record("Demo")

        self.acta("stop", "--solo-local")
        result = self.acta("procesar", str(folder))

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("claude"), [])
        self.assertTrue(json.loads((folder / "sesion.json").read_text())["solo_local"])

    def test_claude_failure_keeps_transcript_and_explains_retry(self):
        folder = self.record("Demo")

        result = self.acta("stop", FAKE_CLAUDE_FAIL="1")

        self.assertEqual(result.returncode, 5)
        self.assertIn("claude boom", result.stderr)
        self.assertIn("acta procesar", result.stderr)
        self.assertFalse((folder / "acta.md").exists())
        self.assertTrue((folder / "transcripcion.txt").exists())

    def test_empty_claude_answer_is_a_failure(self):
        folder = self.record("Demo")

        result = self.acta("stop", FAKE_CLAUDE_EMPTY="1")

        self.assertEqual(result.returncode, 5)
        self.assertFalse((folder / "acta.md").exists())

    def test_procesar_retries_only_the_minutes(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")

        result = self.acta("procesar")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("\n\nResumen de prueba.\n" + APPENDIX_HEADING, (folder / "acta.md").read_text())
        self.assertEqual(len(self.calls("whisper-cli")), 1)

    def test_minutes_end_with_the_verbatim_transcript_as_an_appendix(self):
        folder = self.record("Demo")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        minutes = (folder / "acta.md").read_text()
        transcript = (folder / "transcripcion.txt").read_text()
        body, appendix = minutes.split(APPENDIX_HEADING)
        self.assertTrue(body.endswith("Resumen de prueba.\n"))
        self.assertIn("No la compartas sin revisarla.", appendix)
        self.assertTrue(appendix.endswith("\n```text\n" + transcript + "```\n"), appendix)
        self.assertIn("[00:00:00] Otros: Hemos decidido publicar la versión dos el viernes.", appendix)
        self.assertNotIn(APPENDIX_HEADING.strip(), (self.fake_dir / "claude.stdin").read_text())

    def test_appendix_fence_survives_backticks_in_the_transcript(self):
        folder = self.record("Demo")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        (folder / "transcripcion.txt").write_text("[00:00:01] Yo: usa ``` aquí\n")

        self.assertEqual(self.acta("procesar").returncode, 0)

        appendix = (folder / "acta.md").read_text().split(APPENDIX_HEADING)[1]
        self.assertTrue(appendix.endswith("\n````text\n[00:00:01] Yo: usa ``` aquí\n````\n"), appendix)

    def test_a_claude_that_never_answers_is_stopped_and_the_transcript_kept(self):
        folder = self.record("Demo")

        result = self.acta("stop", ACTA_CLAUDE_TIMEOUT="1", FAKE_CLAUDE_SLEEP="30")

        self.assertEqual(result.returncode, 5)
        self.assertIn("claude no respondió en 1 s.", result.stderr)
        self.assertIn("acta procesar", result.stderr)
        self.assertFalse((folder / "acta.md").exists())
        self.assertTrue((folder / "transcripcion.txt").exists())
        child = int((self.fake_dir / "claude.child").read_text())
        with self.assertRaises(ProcessLookupError, msg="claude's own children must be stopped too"):
            os.kill(child, 0)

    def claude_answers(self, text: str) -> str:
        answer = self.fake_dir / "claude.answer"
        answer.write_text(text)
        return str(answer)

    def test_timestamps_missing_from_the_transcript_are_flagged_for_the_reviewer(self):
        folder = self.record("Demo")
        answer = self.claude_answers(
            "# Acta\n\n## 1. Resumen\n\nResumen de prueba.\n\n## 3. Decisiones\n\n"
            "1. Publicar el viernes (acuerdo) [00:00:00]\n2. Revisar precios (propuesta) [00:09:59]\n"
            "3. Migrar después [00:00:00-00:12:34]\n")

        self.assertEqual(self.acta("stop", FAKE_CLAUDE_OUTPUT=answer).returncode, 0)

        body = (folder / "acta.md").read_text().split(APPENDIX_HEADING)[0]
        self.assertTrue(body.endswith(
            "3. Migrar después [00:00:00-00:12:34]\n\n## Notas para el revisor\n\n"
            "- Estas marcas de tiempo no aparecen en la transcripción; revísalas: [00:09:59], [00:12:34].\n"), body)

    def test_flagged_timestamps_join_claudes_own_reviewer_notes(self):
        folder = self.record("Demo")
        answer = self.claude_answers(
            "Resumen de prueba [00:07:00].\n\n## Notas para el revisor\n\n- Dudas sobre quién habla.\n")

        self.assertEqual(self.acta("stop", FAKE_CLAUDE_OUTPUT=answer).returncode, 0)

        body = (folder / "acta.md").read_text().split(APPENDIX_HEADING)[0]
        self.assertEqual(body.count("## Notas para el revisor"), 1)
        self.assertTrue(body.endswith(
            "- Dudas sobre quién habla.\n"
            "- Estas marcas de tiempo no aparecen en la transcripción; revísalas: [00:07:00].\n"), body)

    def test_an_acta_whose_timestamps_all_exist_gets_no_extra_note(self):
        folder = self.record("Demo")
        answer = self.claude_answers("Resumen de prueba [00:00:00].\n")

        self.assertEqual(self.acta("stop", FAKE_CLAUDE_OUTPUT=answer).returncode, 0)

        self.assertNotIn("Notas para el revisor", (folder / "acta.md").read_text())

    def test_timestamps_up_to_two_seconds_off_are_moved_to_the_transcript_line(self):
        folder = self.record("Demo")
        answer = self.claude_answers(
            "Especificación [00:01:04] y cierre [01:02:01], tramo [00:00:02-00:01:00], "
            "hora de la cita 10:30 (sin corchetes) y [00:01:05] lejos.\n")

        self.assertEqual(self.acta("stop", FAKE_CLAUDE_OUTPUT=answer).returncode, 0)

        body = (folder / "acta.md").read_text().split(APPENDIX_HEADING)[0]
        self.assertIn("Especificación [00:01:02] y cierre [01:02:03], tramo [00:00:00-00:01:02], "
                      "hora de la cita 10:30 (sin corchetes) y [00:01:05] lejos.\n", body)
        self.assertTrue(body.endswith(
            "- Estas marcas de tiempo no aparecen en la transcripción; revísalas: [00:01:05].\n"), body)


if __name__ == "__main__":
    unittest.main()


class CustomPromptTest(ActaTestCase):
    """ACTA_PROMPT replaces the bundled prompt-acta.md / prompt-acta.en.md."""

    def test_acta_prompt_replaces_the_bundled_rules_for_spanish_and_english_minutes(self):
        custom = self.tmp / "my-prompt.md"
        custom.write_text("Write three bullet points.\n", encoding="utf-8")
        for language, tag in (("es", "transcripcion"), ("en", "transcript")):
            folder = self.record("Demo", "--idioma-acta", language)

            result = self.acta("stop", ACTA_PROMPT=str(custom))

            self.assertEqual(result.returncode, 0, result.stderr)
            transcript = (folder / "transcripcion.txt").read_text()
            stdin = (self.fake_dir / "claude.stdin").read_text()
            self.assertEqual(stdin, f"<{tag}>\n{transcript}</{tag}>\n\nWrite three bullet points.\n")
            self.assertTrue((folder / "acta.md").exists())

    def test_a_missing_acta_prompt_file_fails_with_exit_5_and_keeps_the_transcript(self):
        folder = self.record("Demo")
        missing = self.tmp / "no-such-prompt.md"

        result = self.acta("stop", ACTA_PROMPT=str(missing))

        self.assertEqual(result.returncode, 5)
        self.assertIn(f"ACTA_PROMPT: no existe {missing}", result.stderr)
        self.assertIn("acta procesar", result.stderr)
        self.assertEqual(self.calls("claude"), [])
        self.assertTrue((folder / "transcripcion.txt").exists())
        self.assertFalse((folder / "acta.md").exists())


class MinutesWriterPortTest(ActaTestCase):
    """write_minutes depends on the MinutesWriter port, not on the claude CLI."""

    def test_write_minutes_sends_the_composed_input_to_the_writer_it_is_given(self):
        import sys
        sys.path.insert(0, str(REPO))
        from acta import config, minutes

        folder = self.record("Demo")
        transcript = "[00:00:01] Yo: hola\n"
        (folder / "transcripcion.txt").write_text(transcript, encoding="utf-8")

        class FakeWriter:
            def write(self, message, text, cwd):
                self.received = (message, text, cwd)
                return "## Resumen\n\nSaludo [00:00:01].\n"

        writer = FakeWriter()
        written = minutes.write_minutes(config.load(self.env), folder, writer=writer)

        self.assertEqual(writer.received, (MESSAGE, minutes_stdin(transcript), folder))
        self.assertIn("## Resumen\n\nSaludo [00:00:01].\n", written.read_text())
        self.assertEqual(self.calls("claude"), [])

    def test_a_writer_failure_ends_with_exit_5_and_the_retry_hint(self):
        import sys
        sys.path.insert(0, str(REPO))
        from acta import config, minutes
        from acta.config import ActaError

        folder = self.record("Demo")
        (folder / "transcripcion.txt").write_text("[00:00:01] Yo: hola\n", encoding="utf-8")

        class BrokenWriter:
            def write(self, message, text, cwd):
                raise ActaError("model unavailable", 3)

        with self.assertRaises(ActaError) as raised:
            minutes.write_minutes(config.load(self.env), folder, writer=BrokenWriter())

        self.assertEqual(raised.exception.code, 5)
        self.assertIn("model unavailable", str(raised.exception))
        self.assertIn("acta procesar", str(raised.exception))
        self.assertFalse((folder / "acta.md").exists())


class SharedHeadingsTest(unittest.TestCase):
    """The viewer (ActaBarCore) finds the appendix by the exact heading acta/minutes.py writes."""

    def test_the_prompt_asks_for_reviewer_notes_in_one_final_block(self):
        import sys
        sys.path.insert(0, str(REPO))
        from acta import minutes

        self.assertEqual(minutes.REVIEWER_NOTES_HEADING, "## Notas para el revisor")
        template = (REPO / "prompt-acta.md").read_text(encoding="utf-8")
        rule = next(line for line in template.splitlines() if minutes.REVIEWER_NOTES_HEADING in line)
        self.assertIn("al final", rule)
        self.assertIn("nunca en el cuerpo", rule)
        swift = (REPO / "tools/ActaBar/Sources/ActaBarCore/Viewer.swift").read_text(encoding="utf-8")
        self.assertIn(f'reviewerNotesHeading = "{minutes.REVIEWER_NOTES_HEADING}"', swift)

    def test_the_app_uses_the_appendix_heading_written_by_acta(self):
        import sys
        sys.path.insert(0, str(REPO))
        from acta import minutes

        swift = (REPO / "tools/ActaBar/Sources/ActaBarCore/Viewer.swift").read_text(encoding="utf-8")
        self.assertIn(f"\n{minutes.APPENDIX_HEADING}\n", minutes.appendix("[00:00:00] Yo: hola\n"))
        self.assertIn(f'appendixHeading = "{minutes.APPENDIX_HEADING}"', swift)
