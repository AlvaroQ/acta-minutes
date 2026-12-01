from __future__ import annotations

import json
import subprocess
import sys
import time
import unittest

from helpers import ACTA, ActaTestCase, pid_alive


class StartTest(ActaTestCase):
    def test_start_records_two_tracks_into_dated_folder(self):
        result = self.acta("start", "Revisión integración cliente")

        self.assertEqual(result.returncode, 0, result.stderr)
        folder = self.session_dir("revision-integracion-cliente")
        self.assertTrue((folder / "yo.pcm").exists())
        self.assertTrue((folder / "otros.pcm").exists())
        self.assertEqual(self.calls("acta-mic"), ["acta-mic "])
        self.assertEqual(self.calls("ffmpeg"), [])
        self.assertEqual(self.calls("audiotee"), ["audiotee --sample-rate 16000"])
        self.assertIn(str(folder), result.stdout)
        self.assertIn("Grabando", self.acta("status").stdout)

    def test_named_microphone_is_passed_to_the_recorder(self):
        self.record("Demo", ACTA_MIC="Anker PowerConf")

        self.assertEqual(self.calls("acta-mic"), ["acta-mic --device Anker PowerConf"])

    def test_start_refuses_a_second_recording(self):
        self.record("Primera")

        result = self.acta("start", "Segunda")

        self.assertEqual(result.returncode, 1)
        self.assertIn("Ya hay una grabación en curso", result.stderr)
        self.assertFalse(self.session_dir("segunda").exists())

    def test_concurrent_starts_record_only_once(self):
        env = {**self.env, "ACTA_ARRANQUE_S": "0.6"}
        starts = [
            subprocess.Popen(
                [sys.executable, str(ACTA), "start", name], env=env,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            )
            for name in ("Uno", "Dos")
        ]
        codes = sorted(process.wait(timeout=30) for process in starts)

        self.assertEqual(codes, [0, 1])
        self.assertEqual(len(self.calls("acta-mic")), 1)
        self.assertEqual(len([p for p in self.actas.iterdir() if p.is_dir()]), 1)

    def test_same_subject_twice_gets_a_numbered_folder(self):
        self.record("Demo")
        self.acta("stop", "--descartar")
        self.session_dir("demo").mkdir()

        result = self.acta("start", "Demo")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.session_dir("demo-2") / "yo.pcm").exists())

    def test_teams_mode_taps_only_teams_audio_processes(self):
        self.record("Demo", ACTA_TAP="teams", ACTA_TEAMS_PIDS="111,222")

        self.assertEqual(
            self.calls("audiotee"), ["audiotee --sample-rate 16000 --include-processes 111 222"]
        )

    def test_teams_mode_without_teams_audio_falls_back_to_system_tap(self):
        result = self.acta("start", "Demo", ACTA_TAP="teams", ACTA_TEAMS_PIDS="")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("audiotee"), ["audiotee --sample-rate 16000"])
        self.assertIn("todo el audio del sistema", result.stderr)

    def test_teams_tap_failure_retries_with_system_tap(self):
        result = self.acta(
            "start", "Demo", ACTA_TAP="teams", ACTA_TEAMS_PIDS="111", FAKE_TAP_FAIL_INCLUDE="1"
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.calls("audiotee"),
            ["audiotee --sample-rate 16000 --include-processes 111", "audiotee --sample-rate 16000"],
        )
        self.assertIn("todo el audio del sistema", result.stderr)

    def test_start_fails_cleanly_when_the_microphone_recorder_dies(self):
        result = self.acta("start", "Demo", FAKE_MIC_FAIL="1")

        self.assertEqual(result.returncode, 3)
        self.assertIn("mic boom", result.stderr)
        self.assertFalse(self.session_dir("demo").exists())
        self.assertIn("No hay ninguna grabación en curso", self.acta("status").stdout)
        self.assertEqual(self.acta("start", "Otra").returncode, 0)

    def test_failed_start_leaves_no_recorder_running(self):
        result = self.acta("start", "Demo", FAKE_MIC_FAIL="1", FAKE_TAP_SLOW_EXIT="1")

        self.assertEqual(result.returncode, 3)
        leftovers = subprocess.run(
            ["pgrep", "-fl", str(self.bin)], capture_output=True, text=True
        ).stdout
        self.assertEqual(leftovers, "")


class StopTest(ActaTestCase):
    def test_stop_without_recording_is_an_error(self):
        result = self.acta("stop")

        self.assertEqual(result.returncode, 1)
        self.assertIn("No hay ninguna grabación en curso", result.stderr)

    def test_stop_descartar_ends_recorders_and_deletes_everything(self):
        folder = self.record("Demo")
        state = json.loads((self.actas / ".sesion-activa.json").read_text())
        pids = [state["mic"]["pid"], state["tap"]["pid"]]

        result = self.acta("stop", "--descartar")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(folder.exists())
        self.assertEqual([pid_alive(pid) for pid in pids], [False, False])
        self.assertEqual(self.calls("whisper-cli"), [])
        self.assertEqual(self.calls("claude"), [])
        self.assertEqual(self.acta("stop").returncode, 1)

    def test_corrupt_state_file_is_reported_without_a_traceback(self):
        self.actas.mkdir()
        (self.actas / ".sesion-activa.json").write_text("{")

        result = self.acta("status")

        self.assertEqual(result.returncode, 1)
        self.assertIn(".sesion-activa.json", result.stderr)
        self.assertNotIn("Traceback", result.stderr)


class WatchdogTest(ActaTestCase):
    def test_watchdog_warns_when_a_track_is_silent(self):
        folder = self.record("Demo", ACTA_VIGILAR_S="0.4", FAKE_TAP_SILENT="1")

        self.wait_for(folder / "avisos.log")

        avisos = (folder / "avisos.log").read_text()
        self.assertIn("otros", avisos)
        self.assertNotIn("micrófono", avisos)

    def test_watchdog_stays_quiet_when_both_tracks_have_signal(self):
        folder = self.record("Demo", ACTA_VIGILAR_S="0.2")

        time.sleep(1.0)

        self.assertFalse((folder / "avisos.log").exists())


if __name__ == "__main__":
    unittest.main()
