from __future__ import annotations

import json
import sys
import time
import unittest

from helpers import REPO, ActaTestCase

sys.path.insert(0, str(REPO))
from acta import capture  # noqa: E402


class SourceStartTest(ActaTestCase):
    def setUp(self):
        super().setUp()
        self.zoom = self.tmp / "Zoom.app"
        self.zoom.mkdir()

    def meta(self, folder):
        return json.loads((folder / "sesion.json").read_text())

    def test_microphone_only_records_one_track(self):
        folder = self.record("Demo", "--fuente", "microfono")

        self.assertEqual(self.calls("audiotee"), [])
        self.assertTrue((folder / "yo.pcm").exists())
        self.assertFalse((folder / "otros.pcm").exists())
        self.assertEqual(self.meta(folder)["fuente"], "microfono")
        status = json.loads(self.acta("status", "--json").stdout)
        self.assertEqual(list(status["pistas"]), ["yo"])
        self.assertEqual(status["fuente"], "microfono")

    def test_microphone_only_session_is_transcribed_and_archived_from_yo(self):
        folder = self.record("Demo", "--fuente", "microfono")

        result = self.acta("stop")

        self.assertEqual(result.returncode, 0, result.stderr)
        whisper = self.calls("whisper-cli")[0]
        self.assertIn(f"-f {folder}/yo.wav", whisper)
        self.assertNotIn(" -di", whisper)
        m4a = [call for call in self.calls("ffmpeg") if call.endswith("reunion.tmp.m4a")][0]
        self.assertEqual(m4a.count(" -i "), 1)
        self.assertIn(f"-i {folder}/yo.wav", m4a)
        self.assertTrue((folder / "acta.md").exists())
        self.assertTrue((folder / "reunion.m4a").exists())
        self.assertNotIn("otros.wav", result.stderr)

    def test_the_acta_header_names_the_source(self):
        for source, label in (("microfono", "Micrófono"), (f"app:{self.zoom}", "Zoom"), ("navegador", "Navegador")):
            folder = self.record(source.split(":")[0].split("/")[-1] or "x", "--fuente", source, ACTA_FUENTE_PIDS="1")
            self.acta("stop")
            header = (folder / "acta.md").read_text().split("\n")[2]
            self.assertIn(f"· {label}", header, source)
            self.assertNotIn("Teams", header, source)

    def test_messages_name_the_source_instead_of_teams(self):
        source = f"app:{self.zoom}"
        probe = self.acta("probar", "--fuente", source, ACTA_FUENTE_PIDS="9", ACTA_PROBAR_S="0.3")
        self.assertIn("Audio de Zoom (otros): con señal", probe.stdout)

        folder = self.record("Demo", "--fuente", "navegador", ACTA_FUENTE_PIDS="9",
                             ACTA_VIGILAR_S="0.4", FAKE_TAP_SILENT="1")
        self.assertIn("otros (navegador)", self.acta("status").stdout)
        self.wait_for(folder / "avisos.log")
        avisos = (folder / "avisos.log").read_text()
        self.assertIn("La pista del navegador (otros) está en silencio", avisos)
        self.assertNotIn("Teams", avisos + probe.stdout)

    def test_microphone_only_watchdog_ignores_the_missing_track(self):
        folder = self.record("Demo", "--fuente", "microfono", ACTA_VIGILAR_S="0.2")

        time.sleep(1.0)

        self.assertFalse((folder / "avisos.log").exists())

    def test_system_source_taps_everything(self):
        folder = self.record("Demo", "--fuente", "sistema")

        self.assertEqual(self.calls("audiotee"), ["audiotee --sample-rate 16000"])
        self.assertEqual(self.meta(folder)["fuente"], "sistema")

    def test_app_source_taps_only_that_app(self):
        source = f"app:{self.zoom}"
        folder = self.record("Demo", "--fuente", source, ACTA_FUENTE_PIDS="333,444")

        self.assertEqual(
            self.calls("audiotee"), ["audiotee --sample-rate 16000 --include-processes 333 444"]
        )
        self.assertEqual(self.meta(folder)["fuente"], source)

    def test_app_source_without_audio_falls_back_to_system_tap(self):
        result = self.acta("start", "Demo", "--fuente", f"app:{self.zoom}", ACTA_FUENTE_PIDS="")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("audiotee"), ["audiotee --sample-rate 16000"])
        self.assertIn("Zoom", result.stderr)
        self.assertIn("todo el audio del sistema", result.stderr)

    def test_browser_source_taps_the_browser_processes(self):
        self.record("Demo", "--fuente", "navegador", ACTA_FUENTE_PIDS="555")

        self.assertEqual(
            self.calls("audiotee"), ["audiotee --sample-rate 16000 --include-processes 555"]
        )

    def test_invalid_sources_are_refused_before_recording(self):
        for source in ("zoom", "app:/no/existe.app", f"app:{self.tmp}"):
            result = self.acta("start", "Demo", "--fuente", source)

            self.assertEqual(result.returncode, 1, source)
            self.assertIn("fuente", result.stderr.lower())
            self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(self.calls("acta-mic"), [])

    def test_settings_file_and_acta_fuente_choose_the_source(self):
        settings = self.tmp / "home" / ".config" / "acta" / "settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text(json.dumps({"source": "microfono"}))
        env = {key: value for key, value in self.env.items() if key != "ACTA_TAP"}
        self.env = env

        self.record("Uno")
        self.assertEqual(self.calls("audiotee"), [])
        self.acta("stop", "--descartar")

        self.record("Dos", ACTA_FUENTE="sistema")
        self.assertEqual(self.calls("audiotee"), ["audiotee --sample-rate 16000"])

    def test_sesiones_reports_the_source(self):
        self.record("Demo", "--fuente", "microfono")

        sessions = json.loads(self.acta("sesiones", "--json").stdout)

        self.assertEqual(sessions[0]["fuente"], "microfono")


class SourceListTest(ActaTestCase):
    def test_fuentes_lists_the_choices_and_the_default(self):
        result = self.acta("fuentes", "--json")

        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(
            [item["id"] for item in data["fuentes"]], ["teams", "navegador", "microfono", "sistema"]
        )
        self.assertEqual(data["predeterminada"], "sistema")
        self.assertTrue(all(item["nombre"] for item in data["fuentes"]))

    def test_probar_with_microphone_only_skips_the_other_track(self):
        result = self.acta("probar", "--fuente", "microfono", ACTA_PROBAR_S="0.3")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("audiotee"), [])
        self.assertIn("Micrófono (yo): con señal", result.stdout)
        self.assertIn("no se graba", result.stdout)


class BundlePidsTest(unittest.TestCase):
    LISTING = "\n".join(
        [
            "  10 /Applications/zoom.us.app/Contents/MacOS/zoom.us",
            "  11 /Applications/zoom.us.app/Contents/Frameworks/caphost.app/Contents/MacOS/caphost",
            "  12 /Applications/zoom.us.application/other",
            "  13 /Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
            "  14 /usr/libexec/something",
        ]
    )

    def test_only_processes_inside_the_bundles_that_core_audio_knows(self):
        pids = capture.bundle_pids(
            self.LISTING, ["/Applications/zoom.us.app"], is_client=lambda pid: pid != 11
        )

        self.assertEqual(pids, [10])

    def test_several_bundles(self):
        pids = capture.bundle_pids(
            self.LISTING,
            ["/Applications/zoom.us.app", "/Applications/Brave Browser.app"],
            is_client=lambda pid: True,
        )

        self.assertEqual(pids, [10, 11, 13])


if __name__ == "__main__":
    unittest.main()
