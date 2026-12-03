"""Minutes drafted by Claude: only the transcript text leaves the machine."""
from __future__ import annotations

import datetime
import re
from pathlib import Path
from typing import Any, Dict, Optional

from . import session
from .config import EXIT_MINUTES, ActaError, Config
from .i18n import tr
from .writer import MinutesWriter, default_writer

MESSAGE = "Redacta el acta siguiendo las instrucciones que acompañan a la transcripción."
MESSAGE_EN = "Write the minutes following the instructions that come with the transcript."


def retry_hint() -> str:
    return tr("La transcripción se conserva; reintenta con: acta procesar",
              "The transcript is kept; retry with: acta procesar")


# The viewer (tools/ActaBar, ActaFormat) finds and folds the appendix by this exact line.
APPENDIX_HEADING = "## Anexo: transcripción automática"
# Claude puts its notes for the reviewer under this heading (prompt-acta.md); the viewer
# highlights that block and its share copy removes it.
REVIEWER_NOTES_HEADING = "## Notas para el revisor"
# The same two headings for meetings in English (prompt-acta.en.md); the viewer knows both.
APPENDIX_HEADING_EN = "## Appendix: automatic transcript"
REVIEWER_NOTES_HEADING_EN = "## Notes for the reviewer"


# `sistema` keeps "Teams": it is the long-standing fallback for Teams calls (pinned by test_minutes).
HEADER_SOURCES = {"teams": "Teams", "navegador": "Navegador", "microfono": "Micrófono", "sistema": "Teams"}
HEADER_SOURCES_EN = {**HEADER_SOURCES, "navegador": "Browser", "microfono": "Microphone"}


def source_label(source: Any, english: bool = False) -> str:
    """How the header names the capture source; sessions recorded before sources were Teams."""
    if isinstance(source, str) and source.startswith("app:"):
        return Path(source[4:]).stem
    return (HEADER_SOURCES_EN if english else HEADER_SOURCES).get(source or "teams", "Teams")


def header(meta: Dict[str, Any]) -> str:
    """Title, date and duration come from the session, so Claude cannot get them wrong."""
    english = session.languages_of(meta)[1] == "en"
    start = datetime.datetime.fromisoformat(meta["inicio"])
    when = f"{'Date' if english else 'Fecha'}: {start:%Y-%m-%d} · {start:%H:%M}"
    if meta.get("fin"):
        end = datetime.datetime.fromisoformat(meta["fin"])
        minutes = max(1, round((end - start).total_seconds() / 60))
        when += f"-{end:%H:%M} ({minutes} min)"
    if english:
        return (
            f"# Minutes · {meta['asunto']}\n\n{when} · {source_label(meta.get('fuente'), english=True)}\n\n"
        )
    return (
        f"# Acta · {meta['asunto']}\n\n{when} · {source_label(meta.get('fuente'))}\n\n"
    )


def _drop_title(text: str) -> str:
    """Removes the title Claude tends to add, since the header already has one."""
    body = text.lstrip("\n")
    if body.startswith("# "):
        body = body.split("\n", 1)[1] if "\n" in body else ""
    return body.lstrip("\n")


def appendix(transcript: str, language: str = "es") -> str:
    """The transcript verbatim, so every cited [hh:mm:ss] can be checked; written by acta, not Claude."""
    longest = max((len(run) for run in re.findall(r"`+", transcript)), default=0)
    fence = "`" * max(3, longest + 1)
    text = transcript if transcript.endswith("\n") else transcript + "\n"
    if language == "en":
        return (
            f"\n---\n\n{APPENDIX_HEADING_EN}\n\n"
            "> Verbatim copy of transcripcion.txt (Whisper, unreviewed): it may contain errors and "
            "wrong Yo/Otros labels. Do not share it without reviewing it.\n\n"
            f"{fence}text\n{text}{fence}\n"
        )
    return (
        f"\n---\n\n{APPENDIX_HEADING}\n\n"
        "> Copia literal de transcripcion.txt (Whisper, sin revisar): puede tener errores y "
        "etiquetas Yo/Otros equivocadas. No la compartas sin revisarla.\n\n"
        f"{fence}text\n{text}{fence}\n"
    )


def compose_input(template: str, transcript: str, glossary: str, language: str) -> str:
    """The transcript first, fenced as data, then the glossary, then the rules: long material
    before the instructions, and nothing said in the meeting can pass for an instruction."""
    tag = "transcript" if language == "en" else "transcripcion"
    text = transcript if transcript.endswith("\n") else transcript + "\n"
    fenced = f"<{tag}>\n{text}</{tag}>\n\n"
    if glossary and language == "en":
        fenced += ("<glossary>\nCorrect spelling of names and terms; use it if the transcript misspells "
                   f"them: {glossary}\n</glossary>\n\n")
    elif glossary:
        # Whisper may still misspell names the glossary lists; Claude fixes them in the acta.
        fenced += ("<glosario>\nOrtografía correcta de nombres y términos; úsala si la transcripción "
                   f"los escribe mal: {glossary}\n</glosario>\n\n")
    return fenced + template


TIMESTAMP = re.compile(r"\b(\d{2}):(\d{2}):(\d{2})\b")
# Claude sometimes cites a second inside a Whisper segment instead of the line's own start.
SNAP_SECONDS = 2


def _seconds(stamp: str) -> int:
    hours, minutes, seconds = (int(part) for part in stamp.split(":"))
    return hours * 3600 + minutes * 60 + seconds


def check_timestamps(body: str, transcript: str, language: str) -> str:
    """Moves every bracketed [hh:mm:ss] up to SNAP_SECONDS off onto its transcript line, so the
    viewer jumps to it, and adds a reviewer note listing the ones no transcript line is near."""
    known = sorted({_seconds(stamp) for stamp in re.findall(r"^\[(\d{2}:\d{2}:\d{2})\]", transcript, flags=re.MULTILINE)})
    unknown: list = []

    def snap(match: "re.Match[str]") -> str:
        stamp = match.group(0)
        value = _seconds(stamp)
        nearest = min(known, key=lambda line: abs(line - value), default=None)
        if nearest is not None and abs(nearest - value) <= SNAP_SECONDS:
            return f"{nearest // 3600:02d}:{nearest % 3600 // 60:02d}:{nearest % 60:02d}"
        if stamp not in unknown:
            unknown.append(stamp)
        return stamp

    body = re.sub(r"\[[^\]\n]*\]", lambda bracket: TIMESTAMP.sub(snap, bracket.group(0)), body)
    if not unknown:
        return body
    stamps = ", ".join(f"[{stamp}]" for stamp in unknown)
    heading = REVIEWER_NOTES_HEADING_EN if language == "en" else REVIEWER_NOTES_HEADING
    note = (f"- These timestamps do not appear in the transcript; check them: {stamps}.\n" if language == "en"
            else f"- Estas marcas de tiempo no aparecen en la transcripción; revísalas: {stamps}.\n")
    if f"\n{heading}\n" in f"\n{body}":
        return body + note
    return body + f"\n{heading}\n\n" + note


def prompt_template(cfg: Config, language: str) -> Path:
    """The `prompt` setting (or ACTA_PROMPT) when set, otherwise prompt-acta.md (prompt-acta.en.md for minutes in English)."""
    if cfg.custom_prompt is not None:
        if not cfg.custom_prompt.is_file():
            raise ActaError(tr(f"ACTA_PROMPT: no existe {cfg.custom_prompt}.",
                               f"ACTA_PROMPT: {cfg.custom_prompt} does not exist.")
                            + f"\n{retry_hint()}", EXIT_MINUTES)
        return cfg.custom_prompt
    prompt = cfg.prompt_template
    return prompt.with_name("prompt-acta.en.md") if language == "en" else prompt


def write_minutes(cfg: Config, folder: Path, writer: Optional[MinutesWriter] = None) -> Path:
    """transcript + glossary + prompt -> MinutesWriter (by default `claude -p`) -> acta.md"""
    language = session.languages(folder)[1]
    template = prompt_template(cfg, language).read_text(encoding="utf-8")
    transcript = (folder / "transcripcion.txt").read_text(encoding="utf-8")
    writer = writer or default_writer(cfg)
    try:
        answer = writer.write(MESSAGE_EN if language == "en" else MESSAGE,
                              compose_input(template, transcript, cfg.glossary_terms(), language), folder)
    except ActaError as error:
        raise ActaError(f"{error}\n{retry_hint()}", EXIT_MINUTES) from error
    minutes = folder / "acta.md"
    body = check_timestamps(_drop_title(answer).rstrip("\n") + "\n", transcript, language)
    minutes.write_text(header(session.read_meta(folder)) + body + appendix(transcript, language), encoding="utf-8")
    return minutes
