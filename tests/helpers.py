"""Shared fixture: runs the real `bin/acta` against fake external tools on PATH."""
from __future__ import annotations

import datetime
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ACTA = REPO / "bin" / "acta"


def minutes_stdin(transcript: str, language: str = "es", glossary: str = "") -> str:
    """What claude reads: the transcript fenced as data first, then the glossary, then the rules."""
    tag, prompt = ("transcript", "prompt-acta.en.md") if language == "en" else ("transcripcion", "prompt-acta.md")
    fenced = f"<{tag}>\n{transcript}</{tag}>\n\n"
    if glossary and language == "en":
        fenced += ("<glossary>\nCorrect spelling of names and terms; use it if the transcript misspells "
                   f"them: {glossary}\n</glossary>\n\n")
    elif glossary:
        fenced += ("<glosario>\nOrtografía correcta de nombres y términos; úsala si la transcripción "
                   f"los escribe mal: {glossary}\n</glosario>\n\n")
    return fenced + (REPO / prompt).read_text(encoding="utf-8")

FAKE_FFMPEG = r"""#!/bin/sh
echo "ffmpeg $*" >> "$FAKE_LOG"
for last; do :; done
case "$last" in
  *.m4a) [ -n "$FAKE_FFMPEG_M4A_FAIL" ] && { echo "aac boom" >&2; exit 1; } ;;
esac
printf 'RIFFstereo' > "$last"
"""

FAKE_MIC = r"""#!/bin/sh
echo "acta-mic $*" >> "$FAKE_LOG"
[ -n "$FAKE_MIC_FAIL" ] && { echo "mic boom" >&2; exit 1; }
if [ -n "$FAKE_MIC_SILENT" ]; then printf '\0\0\0\0\0\0\0\0'; else printf 'abcdefgh'; fi
trap 'exit 0' TERM INT
while :; do sleep 0.05; done
"""

FAKE_AUDIOTEE = r"""#!/bin/sh
echo "audiotee $*" >> "$FAKE_LOG"
case " $* " in
  *" --include-processes "*)
    [ -n "$FAKE_TAP_FAIL_INCLUDE" ] && { echo "pid translation failed" >&2; exit 1; } ;;
esac
[ -n "$FAKE_TAP_FAIL" ] && { echo "tap boom" >&2; exit 1; }
if [ -n "$FAKE_TAP_SILENT" ]; then printf '\0\0\0\0\0\0\0\0'; else printf 'abcdefgh'; fi
if [ -n "$FAKE_TAP_SLOW_EXIT" ]; then trap 'sleep 1; exit 0' TERM INT; else trap 'exit 0' TERM INT; fi
while :; do sleep 0.05; done
"""

FAKE_WHISPER = r"""#!/bin/sh
echo "whisper-cli $*" >> "$FAKE_LOG"
[ -n "$FAKE_WHISPER_FAIL" ] && { echo "whisper boom" >&2; exit 1; }
out=""
while [ $# -gt 0 ]; do [ "$1" = "-of" ] && out="$2"; shift; done
cat > "$out.srt" <<'EOF'
1
00:00:00,030 --> 00:00:09,370
(speaker 1) Hemos decidido publicar la versión dos el viernes.

2
00:01:02,500 --> 00:01:08,000
(speaker 0) De acuerdo, yo envío la especificación.

3
01:02:03,000 --> 01:02:05,000
(speaker ?) Vale.
EOF
"""

FAKE_CLAUDE = r"""#!/bin/sh
echo "claude $*" >> "$FAKE_LOG"
cat > "$FAKE_DIR/claude.stdin"
pwd -P > "$FAKE_DIR/claude.cwd"
[ -n "$FAKE_CLAUDE_FAIL" ] && { echo "claude boom" >&2; exit 1; }
[ -n "$FAKE_CLAUDE_SLEEP" ] && { sleep "$FAKE_CLAUDE_SLEEP" & echo $! > "$FAKE_DIR/claude.child"; echo $$ > "$FAKE_DIR/claude.pid"; wait $!; }
[ -n "$FAKE_CLAUDE_OUTPUT" ] && { cat "$FAKE_CLAUDE_OUTPUT"; exit 0; }
[ -n "$FAKE_CLAUDE_EMPTY" ] && exit 0
printf '# Acta\n\nResumen de prueba.\n'
"""

FAKE_LOGGER = r"""#!/bin/sh
echo "$(basename "$0") $*" >> "$FAKE_LOG"
"""


class ActaTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="acta-test-")).resolve()
        self.bin = self.tmp / "bin"
        self.actas = self.tmp / "Actas"
        self.models = self.tmp / "models"
        self.fake_dir = self.tmp / "fake"
        for d in (self.bin, self.models, self.fake_dir):
            d.mkdir()
        fakes = {
            "ffmpeg": FAKE_FFMPEG,
            "acta-mic": FAKE_MIC,
            "audiotee": FAKE_AUDIOTEE,
            "whisper-cli": FAKE_WHISPER,
            "claude": FAKE_CLAUDE,
            "open": FAKE_LOGGER,
            "afplay": FAKE_LOGGER,
            "osascript": FAKE_LOGGER,
        }
        for name, body in fakes.items():
            path = self.bin / name
            path.write_text(body)
            path.chmod(0o755)
        (self.models / "ggml-large-v3-turbo.bin").write_bytes(b"model")
        (self.models / "ggml-silero-v5.1.2.bin").write_bytes(b"vad")
        self.log = self.fake_dir / "calls.log"
        self.log.write_text("")
        self.env = {
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "HOME": str(self.tmp / "home"),
            "ACTA_DIR": str(self.actas),
            "ACTA_MODELS_DIR": str(self.models),
            "ACTA_TAP": "sistema",
            "ACTA_INTERFAZ": "es",  # the suite asserts Spanish text whatever the machine language
            "ACTA_ARRANQUE_S": "0.3",
            "ACTA_VIGILAR_S": "0",
            "ACTA_NOTIFICAR": "0",
            "ACTA_ABRIR": "0",
            "FAKE_LOG": str(self.log),
            "FAKE_DIR": str(self.fake_dir),
        }

    def tearDown(self):
        subprocess.run(["pkill", "-KILL", "-f", str(self.tmp)], check=False)
        shutil.rmtree(self.tmp, ignore_errors=True)

    def acta(self, *args: str, **env: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            [sys.executable, str(ACTA), *args],
            env={**self.env, **env},
            capture_output=True,
            text=True,
            timeout=60,
        )

    def calls(self, tool: str) -> list[str]:
        prefix = tool + " "
        return [line for line in self.log.read_text().splitlines() if line.startswith(prefix)]

    def session_dir(self, slug: str) -> Path:
        return self.actas / f"{datetime.date.today().isoformat()}-{slug}"

    def record(self, asunto: str = "Demo", *start_args: str, **env: str) -> Path:
        """Starts a recording and returns its folder, failing the test if start fails."""
        result = self.acta("start", asunto, *start_args, **env)
        self.assertEqual(result.returncode, 0, result.stderr)
        return self.session_dir(asunto.lower())

    def wait_for(self, path: Path, timeout: float = 5.0) -> None:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if path.exists() and path.stat().st_size > 0:
                return
            time.sleep(0.05)
        self.fail(f"{path} was not written within {timeout}s")


def pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True
