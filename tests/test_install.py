"""`scripts/install.sh`: the one-step installer, run against fake tools in a throwaway copy."""
from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

LOGGER = '#!/bin/sh\necho "$(basename "$0") $*" >> "$FAKE_LOG"\n'


class InstallTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="acta-install-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.root = self.tmp / "repo"
        (self.root / "scripts").mkdir(parents=True)
        (self.root / "bin").mkdir()
        shutil.copy(REPO / "scripts" / "install.sh", self.root / "scripts" / "install.sh")
        for name in ("install-tools.sh", "create-signing-cert.sh", "build-menubar.sh"):
            self.script(self.root / "scripts" / name, LOGGER)
        self.script(self.root / "bin" / "acta", LOGGER)
        self.home = self.tmp / "home"
        self.home.mkdir()
        self.models = self.home / "whisper-models"
        self.fakes = self.tmp / "fakes"
        self.fakes.mkdir()
        self.log = self.tmp / "calls.log"
        self.log.touch()
        for name in ("brew", "whisper-cli", "ffmpeg", "claude", "swift"):
            self.fake(name)
        self.script(self.fakes / "sw_vers", '#!/bin/sh\necho "${FAKE_MACOS:-15.1}"\n')
        self.script(self.fakes / "xcode-select", '#!/bin/sh\necho /Library/Developer/CommandLineTools\n')
        self.script(self.fakes / "curl", LOGGER + 'out=""\nwhile [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done\necho model > "$out"\n')

    def script(self, path: Path, body: str) -> None:
        path.write_text(body)
        path.chmod(0o755)

    def fake(self, name: str) -> None:
        self.script(self.fakes / name, LOGGER)

    def remove(self, name: str) -> None:
        (self.fakes / name).unlink()

    def models_present(self) -> None:
        self.models.mkdir(parents=True, exist_ok=True)
        for name in ("ggml-large-v3-turbo.bin", "ggml-silero-v5.1.2.bin"):
            (self.models / name).write_text("model")

    def install(self, *args: str, answers: str = "", **env: str) -> subprocess.CompletedProcess:
        environment = {
            "HOME": str(self.home),
            "PATH": f"{self.fakes}:/usr/bin:/bin",
            "FAKE_LOG": str(self.log),
            "LANG": "en_US.UTF-8",
            **env,
        }
        return subprocess.run(
            ["/bin/bash", str(self.root / "scripts" / "install.sh"), *args],
            input=answers, capture_output=True, text=True, env=environment, timeout=60,
        )

    def calls(self, prefix: str) -> list[str]:
        return [line for line in self.log.read_text().splitlines() if line.startswith(prefix)]

    def test_everything_present_installs_tools_link_and_app_without_downloads(self):
        self.models_present()

        result = self.install("--yes")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls("install-tools.sh"), ["install-tools.sh "])
        self.assertEqual(self.calls("brew install"), [])
        self.assertEqual(self.calls("curl"), [])
        link = self.home / ".local" / "bin" / "acta"
        self.assertEqual(os.readlink(link), str(self.root / "bin" / "acta"))
        self.assertEqual(self.calls("create-signing-cert.sh"), ["create-signing-cert.sh "])
        self.assertEqual(self.calls("build-menubar.sh"), ["build-menubar.sh "])
        self.assertFalse((self.home / "Actas").exists())
        self.assertFalse((self.home / ".config").exists())

    def test_missing_homebrew_dependencies_are_installed_after_yes(self):
        self.models_present()
        self.remove("whisper-cli")
        self.remove("ffmpeg")

        result = self.install("--yes")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls("brew install"), ["brew install whisper-cpp ffmpeg"])

    def test_declining_the_dependencies_stops_before_building_anything(self):
        self.models_present()
        self.remove("ffmpeg")

        result = self.install(answers="n\n")

        self.assertEqual(result.returncode, 1)
        self.assertIn("ffmpeg", result.stdout + result.stderr)
        self.assertEqual(self.calls("brew install"), [])
        self.assertEqual(self.calls("install-tools.sh"), [])

    def test_without_homebrew_it_explains_and_installs_nothing(self):
        self.remove("brew")
        self.remove("ffmpeg")

        result = self.install("--yes")

        self.assertEqual(result.returncode, 1)
        self.assertIn("https://brew.sh", result.stdout + result.stderr)
        self.assertEqual(self.calls("install-tools.sh"), [])

    def test_missing_models_are_downloaded_into_the_models_folder(self):
        result = self.install("--yes", "--no-app")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        downloads = self.calls("curl")
        self.assertEqual(len(downloads), 2, downloads)
        self.assertTrue(any("ggml-large-v3-turbo.bin" in call and "huggingface.co" in call for call in downloads))
        self.assertTrue(any("ggml-silero-v5.1.2.bin" in call for call in downloads))
        self.assertTrue((self.models / "ggml-large-v3-turbo.bin").exists())

    def test_declining_the_large_model_skips_it_and_says_how_to_get_it(self):
        result = self.install("--no-app", answers="n\n")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((self.models / "ggml-large-v3-turbo.bin").exists())
        self.assertIn("ggml-large-v3-turbo.bin", result.stdout)

    def test_a_second_run_downloads_and_installs_nothing_new(self):
        self.install("--yes")
        self.log.write_text("")

        result = self.install("--yes")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls("curl"), [])
        self.assertEqual(self.calls("brew install"), [])

    def test_an_existing_acta_link_elsewhere_is_kept(self):
        self.models_present()
        link = self.home / ".local" / "bin" / "acta"
        link.parent.mkdir(parents=True)
        link.symlink_to("/somewhere/else/acta")

        result = self.install("--yes", "--no-app")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(os.readlink(link), "/somewhere/else/acta")
        self.assertIn("/somewhere/else/acta", result.stdout)

    def test_a_dangling_acta_link_is_kept_but_reported_as_broken(self):
        self.models_present()
        link = self.home / ".local" / "bin" / "acta"
        link.parent.mkdir(parents=True)
        link.symlink_to("/nonexistent/old-clone/bin/acta")

        result = self.install("--yes", "--no-app")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(os.readlink(link), "/nonexistent/old-clone/bin/acta")
        self.assertIn("does not exist", result.stdout)
        self.assertIn(f"ln -sf {self.root / 'bin' / 'acta'}", result.stdout)

    def test_a_file_where_the_link_folder_should_be_stops_before_any_work(self):
        (self.home / ".local").mkdir()
        (self.home / ".local" / "bin").write_text("not a folder")

        result = self.install("--yes", "--no-app")

        self.assertEqual(result.returncode, 1)
        self.assertIn(".local/bin", result.stderr)
        self.assertEqual(self.calls("install-tools.sh"), [])

    def test_missing_claude_is_reported_not_installed(self):
        self.models_present()
        self.remove("claude")

        result = self.install("--yes", "--no-app")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Claude Code", result.stdout)
        self.assertEqual(self.calls("brew install"), [])

    def test_no_app_skips_the_certificate_and_the_app(self):
        self.models_present()

        result = self.install("--yes", "--no-app")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls("create-signing-cert.sh"), [])
        self.assertEqual(self.calls("build-menubar.sh"), [])

    def test_an_old_macos_is_refused(self):
        result = self.install("--yes", FAKE_MACOS="13.6")

        self.assertEqual(result.returncode, 1)
        self.assertIn("14.2", result.stdout + result.stderr)
        self.assertEqual(self.calls("install-tools.sh"), [])

    def test_spanish_messages_follow_the_system_language(self):
        self.models_present()

        result = self.install("--yes", "--no-app", LANG="es_ES.UTF-8")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Instalación terminada", result.stdout)

    def test_help_lists_the_options(self):
        result = self.install("--help")

        self.assertEqual(result.returncode, 0)
        for option in ("--yes", "--no-app", "--help"):
            self.assertIn(option, result.stdout)


if __name__ == "__main__":
    unittest.main()
