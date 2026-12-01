from __future__ import annotations

import datetime
import json
import re
import unittest

from helpers import REPO, ActaTestCase

MESSAGE = "Redacta el acta siguiendo las instrucciones del inicio."
APPENDIX_HEADING = "\n---\n\n## Anexo: transcripción automática\n"


class MinutesTest(ActaTestCase):
    def test_the_glossary_also_reaches_claude_before_the_transcript(self):
        self.actas.mkdir()
        (self.actas / "glosario.txt").write_text("Kubernetes, Terraform\nGrafana\n")
        folder = self.record("Demo")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        template = (REPO / "prompt-acta.md").read_text()
        transcript = (folder / "transcripcion.txt").read_text()
        glossary = ("\nGlosario (ortografía correcta de nombres y términos; úsala si la transcripción "
                    "los escribe mal): Kubernetes, Terraform Grafana\n")
        self.assertEqual((self.fake_dir / "claude.stdin").read_text(), template + glossary + "\n" + transcript)

    def test_stop_sends_template_and_transcript_to_claude_opus(self):
        folder = self.record("Demo")

        result = self.acta("stop", ACTA_ABRIR="1")

        self.assertEqual(result.returncode, 0, result.stderr)
        call = self.calls("claude")[0]
        self.assertTrue(call.startswith("claude -p --model opus "), call)
        self.assertTrue(call.endswith(MESSAGE), call)
        template = (REPO / "prompt-acta.md").read_text()
        transcript = (folder / "transcripcion.txt").read_text()
        self.assertEqual((self.fake_dir / "claude.stdin").read_text(), template + "\n" + transcript)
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
        self.assertIn("pendiente de revisión", minutes)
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


if __name__ == "__main__":
    unittest.main()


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
