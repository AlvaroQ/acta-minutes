"""Settings read from the environment and ~/.config/acta/settings.json, plus lookup of the external tools."""
from __future__ import annotations

import os
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Any, List, Mapping, Optional

from .i18n import tr

REPO = Path(__file__).resolve().parent.parent

# Recorders built by scripts/install-tools.sh into vendor/bin.
VENDORED_TOOLS = ("audiotee", "acta-mic")

EXIT_STATE = 1
EXIT_CAPTURE = 3
EXIT_TRANSCRIPT = 4
EXIT_MINUTES = 5


class ActaError(Exception):
    """A failure the user can act on; `code` becomes the process exit status."""

    def __init__(self, message: str, code: int = EXIT_STATE):
        super().__init__(message)
        self.code = code


@dataclass(frozen=True)
class Config:
    actas_dir: Path
    model: Path
    vad_model: Path
    glossary: Path
    prompt_template: Path
    mic: str
    tap_mode: str  # the capture source: teams, navegador, microfono, sistema or app:<path>
    teams_pids: Optional[List[int]]
    source_pids: Optional[List[int]]  # test hook, like teams_pids, for navegador and app sources
    claude_model: str
    startup_wait: float
    watch_after: float
    check_seconds: float
    notify: bool
    open_minutes: bool
    spoken_language: str = "es"  # whisper -l for new recordings: es, en or auto
    acta_language: str = "es"  # language of the acta of new recordings: es or en
    tone: bool = True  # a short sound on this Mac when a recording starts and stops
    claude_timeout: float = 900.0  # seconds before a claude call that never answers is stopped
    custom_prompt: Optional[Path] = None  # prompt / ACTA_PROMPT: replaces the bundled prompt for every language
    settings: Any = None  # settings.Effective: values, origins and problems of the shared file

    def glossary_terms(self) -> str:
        """The glossary on one line (Whisper's --prompt and the minutes prompt); empty without a file."""
        if not self.glossary.exists():
            return ""
        return " ".join(self.glossary.read_text(encoding="utf-8").split())

    def tool(self, name: str) -> str:
        """Absolute path of an external tool, or an actionable error."""
        found = shutil.which(name)
        if name in VENDORED_TOOLS:
            vendored = REPO / "vendor" / "bin" / name
            if not found and vendored.exists():
                found = str(vendored)
            if not found:
                raise ActaError(
                    tr(f"No encuentro {name}. Ejecuta scripts/install-tools.sh.",
                       f"Cannot find {name}. Run scripts/install-tools.sh."), EXIT_CAPTURE
                )
        if not found:
            raise ActaError(tr(f"No encuentro {name} en el PATH.", f"Cannot find {name} in the PATH."), EXIT_CAPTURE)
        return found


def _parse_pids(value: Optional[str]) -> Optional[List[int]]:
    if value is None:
        return None
    return [int(part) for part in value.split(",") if part.strip()]


def load(env: Mapping[str, str] = os.environ) -> Config:
    from . import settings as shared  # settings imports ActaError from this module

    effective = shared.resolve(env)
    values = dict(effective.values)
    for key in ("tone", "spoken_language", "minutes_language", "interface_language"):
        if effective.origins[key] == shared.ORIGIN_ENV:
            try:
                values[key] = shared.BY_KEY[key].parse(values[key])
            except ValueError as error:
                effective.problems.append(f"{shared.BY_KEY[key].variable} {error}")
                values[key] = shared.BY_KEY[key].default
    actas_dir = Path(env.get("ACTA_DIR") or Path.home() / "Actas").expanduser()
    models_dir = Path(env.get("ACTA_MODELS_DIR") or Path.home() / "whisper-models").expanduser()
    tap_mode = values["source"]
    variable = effective.variables["source"]
    if variable == "ACTA_TAP" and tap_mode not in ("teams", "sistema"):
        raise ActaError(tr(f"ACTA_TAP debe ser 'teams' o 'sistema', no '{tap_mode}'.",
                           f"ACTA_TAP must be 'teams' or 'sistema', not '{tap_mode}'."))
    if effective.origins["source"] == shared.ORIGIN_ENV:
        try:
            tap_mode = shared.BY_KEY["source"].parse(tap_mode)
        except ValueError as error:
            raise ActaError(tr(f"La fuente de {variable} {error}.", f"The source of {variable} {error}.")) from None
    return Config(
        actas_dir=actas_dir,
        model=models_dir / env.get("ACTA_MODEL", "ggml-large-v3-turbo.bin"),
        vad_model=models_dir / env.get("ACTA_VAD_MODEL", "ggml-silero-v5.1.2.bin"),
        glossary=Path(env.get("ACTA_GLOSARIO") or actas_dir / "glosario.txt").expanduser(),
        prompt_template=REPO / "prompt-acta.md",
        mic=values["microphone"],
        tap_mode=tap_mode,
        teams_pids=_parse_pids(env.get("ACTA_TEAMS_PIDS")),
        source_pids=_parse_pids(env.get("ACTA_FUENTE_PIDS")),
        claude_model=values["claude_model"],
        claude_timeout=float(env.get("ACTA_CLAUDE_TIMEOUT", "900")),
        custom_prompt=Path(values["prompt"]).expanduser() if values["prompt"] else None,
        startup_wait=float(env.get("ACTA_ARRANQUE_S", "1.5")),
        watch_after=float(env.get("ACTA_VIGILAR_S", "30")),
        check_seconds=float(env.get("ACTA_PROBAR_S", "8")),
        notify=env.get("ACTA_NOTIFICAR", "1") != "0",
        open_minutes=env.get("ACTA_ABRIR", "1") != "0",
        spoken_language=values["spoken_language"],
        acta_language=values["minutes_language"],
        tone=values["tone"],
        settings=effective,
    )
