"""`acta sesiones` (every session, for the viewer) and `acta borrar` (to the macOS Trash)."""
from __future__ import annotations

import json
import unittest

from helpers import ActaTestCase

FAKE_TRASH = r"""#!/bin/sh
echo "trash $*" >> "$FAKE_LOG"
[ -n "$FAKE_TRASH_FAIL" ] && { echo "trash boom" >&2; exit 5; }
mkdir -p "$FAKE_DIR/Trash"
mv "$1" "$FAKE_DIR/Trash/"
"""

PENDING_KEYS = {"carpeta", "asunto", "inicio", "fin", "solo_local", "grabando", "transcripcion", "acta"}


class SesionesTest(ActaTestCase):
    def test_sesiones_json_lists_every_session_newest_first(self):
        first = self.record("Primera")
        self.acta("stop")
        second = self.record("Segunda")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        live = self.record("Viva")

        result = self.acta("sesiones", "--json")

        self.assertEqual(result.returncode, 0, result.stderr)
        sessions = json.loads(result.stdout)
        self.assertEqual([s["carpeta"] for s in sessions], [str(live), str(second), str(first)])
        live_entry, second_entry, first_entry = sessions
        self.assertEqual((live_entry["grabando"], live_entry["audio"]), (True, True))
        self.assertEqual(first_entry["asunto"], "Primera")
        self.assertTrue(first_entry["audio"])  # reunion.m4a is kept forever
        self.assertIn("fin", first_entry)
        self.assertEqual((second_entry["acta"], second_entry["transcripcion"]), (False, True))
        for entry in sessions:
            for gone in ("validada", "validada_el", "audio_hasta", "audio_borrado_el"):
                self.assertNotIn(gone, entry)

    def test_sesiones_audio_is_false_once_no_audio_is_left(self):
        folder = self.record("Demo")
        self.acta("stop")
        (folder / "reunion.m4a").unlink()

        entry = json.loads(self.acta("sesiones", "--json").stdout)[0]

        self.assertEqual(entry["carpeta"], str(folder))
        self.assertFalse(entry["audio"])

    def test_sesiones_text_lists_folder_subject_and_state(self):
        failed = self.record("Incompleta")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")
        done = self.record("Hecha")
        self.acta("stop")

        result = self.acta("sesiones")

        self.assertEqual(
            result.stdout,
            f"{done.name}  «Hecha»  acta lista\n{failed.name}  «Incompleta»  transcrita, falta el acta\n",
        )

    def test_sesiones_without_sessions(self):
        self.assertEqual(json.loads(self.acta("sesiones", "--json").stdout), [])
        self.assertEqual(self.acta("sesiones").stdout, "No hay sesiones.\n")

    def test_pendientes_json_keeps_exactly_its_fields(self):
        failed = self.record("Incompleta")
        self.acta("stop", FAKE_CLAUDE_FAIL="1")

        sessions = json.loads(self.acta("pendientes", "--json").stdout)

        self.assertEqual([s["carpeta"] for s in sessions], [str(failed)])
        self.assertEqual(set(sessions[0]), PENDING_KEYS)


class BorrarTest(ActaTestCase):
    def setUp(self):
        super().setUp()
        trash = self.bin / "trash"
        trash.write_text(FAKE_TRASH)
        trash.chmod(0o755)

    def test_borrar_moves_the_session_to_the_trash(self):
        folder = self.record("Demo")
        self.acta("stop")

        result = self.acta("borrar", str(folder))

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("trash"), [f"trash {folder}"])
        self.assertFalse(folder.exists())
        self.assertTrue((self.fake_dir / "Trash" / folder.name / "sesion.json").exists())
        self.assertEqual(result.stdout, f"Movida a la Papelera: {folder}\n")

    def test_borrar_refuses_the_live_recording_even_through_a_symlink(self):
        self.actas.mkdir()
        link = self.tmp / "enlace"
        link.symlink_to(self.actas)
        folder = self.record("Demo", ACTA_DIR=str(link))

        result = self.acta("borrar", str(link / folder.name), ACTA_DIR=str(link))

        self.assertEqual(result.returncode, 1)
        self.assertIn("sigue grabando", result.stderr)
        self.assertTrue((folder / "sesion.json").exists())
        self.assertEqual(self.calls("trash"), [])

    def test_borrar_through_a_symlink_trashes_the_real_session(self):
        folder = self.record("Demo")
        self.acta("stop")
        link = self.actas / "enlace"
        link.symlink_to(folder)

        result = self.acta("borrar", str(link))

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("trash"), [f"trash {folder}"])
        self.assertFalse(folder.exists())

    def test_borrar_refuses_a_folder_outside_acta_dir(self):
        outside = self.tmp / "otra" / "2026-01-01-demo"
        outside.mkdir(parents=True)
        (outside / "sesion.json").write_text('{"asunto": "x"}')

        result = self.acta("borrar", str(outside))

        self.assertEqual(result.returncode, 1)
        self.assertIn("no está dentro de", result.stderr)
        self.assertTrue(outside.exists())
        self.assertEqual(self.calls("trash"), [])

    def test_borrar_refuses_acta_dir_itself_and_nested_folders(self):
        folder = self.record("Demo")
        self.acta("stop")
        nested = folder / "sub"
        nested.mkdir()
        (nested / "sesion.json").write_text("{}")
        (self.actas / "sesion.json").write_text("{}")

        for target in (self.actas, nested):
            result = self.acta("borrar", str(target))
            self.assertEqual(result.returncode, 1, target)
            self.assertIn("no está dentro de", result.stderr)
        self.assertEqual(self.calls("trash"), [])

    def test_borrar_refuses_a_folder_without_sesion_json(self):
        self.actas.mkdir()
        stray = self.actas / "fotos"
        stray.mkdir()

        result = self.acta("borrar", str(stray))

        self.assertEqual(result.returncode, 1)
        self.assertIn("sesion.json", result.stderr)
        self.assertTrue(stray.exists())
        self.assertEqual(self.calls("trash"), [])

    def test_borrar_reports_a_trash_failure(self):
        folder = self.record("Demo")
        self.acta("stop")

        result = self.acta("borrar", str(folder), FAKE_TRASH_FAIL="1")

        self.assertEqual(result.returncode, 1)
        self.assertIn("Papelera", result.stderr)
        self.assertIn("trash boom", result.stderr)
        self.assertTrue(folder.exists())

    def test_borrar_requires_a_folder(self):
        result = self.acta("borrar")

        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
