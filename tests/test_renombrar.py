"""`acta renombrar`: changes only the subject (`asunto`) in sesion.json."""
from __future__ import annotations

import json
import unittest

from helpers import ActaTestCase


class RenombrarTest(ActaTestCase):
    def finished(self, subject: str = "Demo"):
        folder = self.record(subject)
        self.acta("stop")
        return folder

    def test_renombrar_changes_only_the_subject(self):
        folder = self.finished()
        meta_before = json.loads((folder / "sesion.json").read_text())
        acta_before = (folder / "acta.md").read_bytes()

        result = self.acta("renombrar", str(folder), "  Retro   de equipo ")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "Renombrada: Retro de equipo\n")
        meta = json.loads((folder / "sesion.json").read_text())
        self.assertEqual(meta, {**meta_before, "asunto": "Retro de equipo"})
        self.assertTrue(folder.exists())
        self.assertEqual((folder / "acta.md").read_bytes(), acta_before)
        self.assertEqual(sorted(p.name for p in folder.iterdir() if p.name.startswith(".")), [])
        listed = json.loads(self.acta("sesiones", "--json").stdout)
        self.assertEqual([s["asunto"] for s in listed], ["Retro de equipo"])

    def test_renombrar_refuses_an_empty_name(self):
        folder = self.finished()
        before = (folder / "sesion.json").read_bytes()

        result = self.acta("renombrar", str(folder), "   ")

        self.assertEqual(result.returncode, 1)
        self.assertIn("El nombre no puede estar vacío", result.stderr)
        self.assertEqual((folder / "sesion.json").read_bytes(), before)

    def test_renombrar_refuses_the_live_recording(self):
        folder = self.record("Demo")
        before = (folder / "sesion.json").read_bytes()

        result = self.acta("renombrar", str(folder), "Otro")

        self.assertEqual(result.returncode, 1)
        self.assertIn("sigue grabando", result.stderr)
        self.assertEqual((folder / "sesion.json").read_bytes(), before)

    def test_renombrar_refuses_a_folder_outside_acta_dir(self):
        outside = self.tmp / "otra" / "2026-01-01-demo"
        outside.mkdir(parents=True)
        (outside / "sesion.json").write_text('{"asunto": "Demo"}')

        result = self.acta("renombrar", str(outside), "Otro")

        self.assertEqual(result.returncode, 1)
        self.assertIn("no está dentro de", result.stderr)
        self.assertEqual(json.loads((outside / "sesion.json").read_text()), {"asunto": "Demo"})

    def test_renombrar_refuses_a_folder_without_sesion_json(self):
        folder = self.actas / "2026-01-01-demo"
        folder.mkdir(parents=True)

        result = self.acta("renombrar", str(folder), "Otro")

        self.assertEqual(result.returncode, 1)
        self.assertIn("falta sesion.json", result.stderr)
        self.assertFalse((folder / "sesion.json").exists())

    def test_renombrar_reports_a_damaged_sesion_json_without_a_traceback(self):
        folder = self.actas / "2026-01-01-demo"
        folder.mkdir(parents=True)
        (folder / "sesion.json").write_text("{")

        result = self.acta("renombrar", str(folder), "Otro")

        self.assertEqual(result.returncode, 1)
        self.assertNotIn("Traceback", result.stderr)
        self.assertIn("sesion.json", result.stderr)
        self.assertEqual((folder / "sesion.json").read_text(), "{")

    def test_help_lists_renombrar(self):
        self.assertIn("renombrar", self.acta("--help").stdout)


if __name__ == "__main__":
    unittest.main()
