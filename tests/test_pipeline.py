from __future__ import annotations

import unittest
import wave

from helpers import REPO, ActaTestCase

EXPECTED_TRANSCRIPT = (
    "[00:00:00] Otros: Hemos decidido publicar la versión dos el viernes.\n"
    "[00:01:02] Yo: De acuerdo, yo envío la especificación.\n"
    "[01:02:03] ?: Vale.\n"
)


class TranscriptionTest(ActaTestCase):
    def test_stop_builds_stereo_wav_and_labelled_transcript(self):
        folder = self.record("Demo")

        # Without reunion.m4a the WAVs stay, so their format can be checked.
        result = self.acta("stop", "--solo-local", FAKE_FFMPEG_M4A_FAIL="1")

        self.assertEqual(result.returncode, 0, result.stderr)
        for track in ("yo", "otros"):
            with wave.open(str(folder / f"{track}.wav")) as wav:
                self.assertEqual(
                    (wav.getframerate(), wav.getnchannels(), wav.getsampwidth()), (16000, 1, 2)
                )
            self.assertFalse((folder / f"{track}.pcm").exists())
        merge = next(call for call in self.calls("ffmpeg") if call.endswith("reunion.wav"))
        self.assertIn(f"-i {folder}/yo.wav -i {folder}/otros.wav", merge)
        self.assertIn("[l][r]join=inputs=2:channel_layout=stereo[a]", merge)
        self.assertTrue(merge.endswith(f"{folder}/reunion.wav"))
        self.assertEqual(
            self.calls("whisper-cli"),
            [
                f"whisper-cli -m {self.models}/ggml-large-v3-turbo.bin -f {folder}/reunion.wav"
                f" -l es --vad -vm {self.models}/ggml-silero-v5.1.2.bin -vmsd 15 -di -np -osrt"
                f" -of {folder}/transcripcion"
            ],
        )
        self.assertEqual((folder / "transcripcion.txt").read_text(), EXPECTED_TRANSCRIPT)

    def test_glossary_is_passed_as_whisper_prompt(self):
        self.actas.mkdir()
        (self.actas / "glosario.txt").write_text("Kubernetes, Terraform, Grafana\n")
        self.record("Demo")

        self.acta("stop", "--solo-local")

        self.assertIn("--prompt Kubernetes, Terraform, Grafana -np", self.calls("whisper-cli")[0])

    def test_whisper_failure_keeps_audio_and_explains_retry(self):
        folder = self.record("Demo")

        result = self.acta("stop", FAKE_WHISPER_FAIL="1")

        self.assertEqual(result.returncode, 4)
        self.assertIn("acta procesar", result.stderr)
        self.assertTrue((folder / "yo.wav").exists())
        self.assertTrue((folder / "otros.wav").exists())
        self.assertFalse((folder / "transcripcion.txt").exists())
        self.assertEqual(self.calls("claude"), [])

    def test_missing_model_is_reported_with_its_path(self):
        self.record("Demo")

        result = self.acta("stop", ACTA_MODEL="no-existe.bin")

        self.assertEqual(result.returncode, 4)
        self.assertIn(f"{self.models}/no-existe.bin", result.stderr)
        self.assertEqual(self.calls("whisper-cli"), [])

    def test_stop_warns_about_a_silent_track(self):
        self.record("Demo", FAKE_TAP_SILENT="1")

        result = self.acta("stop", "--solo-local")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("otros.wav está en silencio", result.stderr)
        self.assertNotIn("yo.wav está en silencio", result.stderr)

    def test_procesar_retries_transcription_from_kept_audio(self):
        folder = self.record("Demo")
        self.acta("stop", "--solo-local", FAKE_WHISPER_FAIL="1")

        result = self.acta("procesar")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((folder / "transcripcion.txt").read_text(), EXPECTED_TRANSCRIPT)


class PromptTemplateTest(unittest.TestCase):
    def test_template_forbids_inventing_and_requires_timestamps(self):
        template = (REPO / "prompt-acta.md").read_text()

        self.assertIn("No inventes decisiones, acciones, nombres, cifras ni fechas.", template)
        self.assertIn("Cita siempre la marca de tiempo", template)

    def test_template_covers_the_whole_meeting_and_its_reasons_not_only_decisions(self):
        for name, phrases in {
            "prompt-acta.md": ("Recorre la transcripción completa", "Contexto y motivos", "Cifras y estimaciones",
                               "Qué ha funcionado", "Acuerdos y principios de trabajo", "(propuesta)",
                               "Ordena por importancia, no por orden de aparición", "veces que el tema vuelve",
                               "como datos"),
            "prompt-acta.en.md": ("Go through the whole transcript", "Context and reasons", "Figures and estimates",
                                  "What worked", "Working agreements and principles", "(proposal)", "as data",
                                  "Order by importance, not by order of appearance", "times the topic comes back"),
        }.items():
            template = (REPO / name).read_text(encoding="utf-8")
            for phrase in phrases:
                self.assertIn(phrase, template, name)
            self.assertNotIn("Teams", template, f"{name} must not assume the capture source")


if __name__ == "__main__":
    unittest.main()
