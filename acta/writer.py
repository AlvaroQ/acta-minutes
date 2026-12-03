"""The port acta uses to have the minutes written, and its only adapter: the claude CLI.

write_minutes (minutes.py) prepares the input and post-processes the answer; a MinutesWriter
only turns that input into the minutes text. Another provider is another adapter here.
"""
from __future__ import annotations

import os
import signal
import subprocess
from pathlib import Path
from typing import Protocol

from .config import EXIT_MINUTES, ActaError, Config
from .i18n import tr

# Keep the user's hooks, MCP servers, instructions (~/.claude/CLAUDE.md, output style) and session
# history out of every claude call: they could alter the result or store the transcript elsewhere.
# `--setting-sources ""` is what keeps CLAUDE.md and the output style out (checked 2026-12-01).
CONTEXT_ISOLATION = [
    "--strict-mcp-config",
    "--disable-slash-commands",
    "--no-session-persistence",
    "--setting-sources", "",
    "--settings", '{"disableAllHooks":true}',
]
# The minutes call also gets no tools at all.
ISOLATION = ["--tools", "", *CONTEXT_ISOLATION]


class MinutesWriter(Protocol):
    def write(self, message: str, text: str, cwd: Path) -> str:
        """Returns the minutes in Markdown for `text` (transcript, glossary and rules).

        `message` is the short request that goes with it and `cwd` the session folder.
        Raises ActaError when no minutes can be written.
        """
        ...


class ClaudeCliWriter:
    """Runs `claude -p` isolated from the user's Claude setup, in its own process group."""

    def __init__(self, cfg: Config):
        self.cfg = cfg

    def write(self, message: str, text: str, cwd: Path) -> str:
        process = subprocess.Popen(
            [self.cfg.tool("claude"), "-p", "--model", self.cfg.claude_model, *ISOLATION, message],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, cwd=cwd, start_new_session=True,
        )
        try:
            stdout, stderr = process.communicate(text, timeout=self.cfg.claude_timeout)
        except subprocess.TimeoutExpired:
            # The process group: a timeout also stops whatever claude started.
            os.killpg(process.pid, signal.SIGKILL)
            process.communicate()
            seconds = f"{self.cfg.claude_timeout:g}"
            raise ActaError(tr(f"claude no respondió en {seconds} s.",
                               f"claude did not answer within {seconds} s."), EXIT_MINUTES) from None
        if process.returncode != 0 or not stdout.strip():
            detail = stderr.strip()[-600:] or tr("claude no devolvió texto.", "claude returned no text.")
            raise ActaError(tr("No se pudo generar el acta con claude.", "Could not generate the minutes with claude.")
                            + f"\n{detail}", EXIT_MINUTES)
        return stdout


def default_writer(cfg: Config) -> MinutesWriter:
    return ClaudeCliWriter(cfg)
