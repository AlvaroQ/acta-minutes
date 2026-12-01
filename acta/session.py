"""Session folders (`~/Actas/AAAA-MM-DD-asunto/`) and the single active recording."""
from __future__ import annotations

import datetime
import json
import os
import re
import tempfile
import unicodedata
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

from .config import ActaError, Config
from .i18n import tr

ACTIVE_FILE = ".sesion-activa.json"
META_FILE = "sesion.json"
AUDIO_FILES = ("yo.pcm", "otros.pcm", "yo.wav", "otros.wav", "reunion.wav")
# Deleted automatically once the result and reunion.m4a exist (acta/archive.py cleanup).


def slugify(subject: str) -> str:
    ascii_text = unicodedata.normalize("NFKD", subject).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", ascii_text.lower()).strip("-") or "reunion"


def create_folder(cfg: Config, subject: str) -> Path:
    base = f"{datetime.date.today().isoformat()}-{slugify(subject)}"
    cfg.actas_dir.mkdir(parents=True, exist_ok=True)
    folder = cfg.actas_dir / base
    suffix = 2
    while folder.exists():
        folder = cfg.actas_dir / f"{base}-{suffix}"
        suffix += 1
    folder.mkdir()
    return folder


def read_json(path: Path) -> Dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path: Path, data: Dict[str, Any]) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def read_active(cfg: Config) -> Optional[Dict[str, Any]]:
    path = cfg.actas_dir / ACTIVE_FILE
    if not path.exists():
        return None
    try:
        return read_json(path)
    except ValueError as error:
        raise ActaError(tr(
            f"{path} está dañado ({error}). Si no hay ninguna grabación en curso, bórralo.",
            f"{path} is damaged ({error}). If no recording is in progress, delete it.",
        )) from error


def write_active(cfg: Config, state: Dict[str, Any]) -> None:
    write_json(cfg.actas_dir / ACTIVE_FILE, state)


def clear_active(cfg: Config) -> None:
    (cfg.actas_dir / ACTIVE_FILE).unlink(missing_ok=True)


MIC_ONLY = "microfono"


def single_track(folder: Path) -> bool:
    """True for a «Solo micrófono» session: only yo was recorded (older sessions have no fuente)."""
    try:
        return read_json(folder / META_FILE).get("fuente") == MIC_ONLY
    except (OSError, ValueError, AttributeError):
        return False


def languages_of(meta: Any) -> Tuple[str, str]:
    """(spoken, acta) language in a sesion.json. A session of the first version has one `idioma`
    for both; sessions without any key are es/es."""
    if not isinstance(meta, dict):
        return "es", "es"
    both = meta.get("idioma") if meta.get("idioma") in ("es", "en") else "es"
    spoken, written = meta.get("idioma_hablado"), meta.get("idioma_acta")
    return (spoken if spoken in ("es", "en", "auto") else both,
            written if written in ("es", "en") else both)


def languages(folder: Path) -> Tuple[str, str]:
    try:
        return languages_of(read_json(folder / META_FILE))
    except (OSError, ValueError):
        return "es", "es"


def read_meta(folder: Path) -> Dict[str, Any]:
    path = folder / META_FILE
    if not path.exists():
        raise ActaError(tr(f"{folder} no es una carpeta de sesión de acta (falta {META_FILE}).",
                           f"{folder} is not an acta session folder ({META_FILE} is missing)."))
    return read_json(path)


def update_meta(folder: Path, **changes: Any) -> Dict[str, Any]:
    meta = read_meta(folder)
    meta.update(changes)
    write_json(folder / META_FILE, meta)
    return meta


def rename(folder: Path, subject: str) -> str:
    """Sets `asunto` in sesion.json, keeping every other key; atomic, never a half-written file."""
    name = " ".join(subject.split())
    if not name:
        raise ActaError(tr("El nombre no puede estar vacío.", "The name cannot be empty."))
    path = folder / META_FILE
    try:
        meta = read_meta(folder)
    except ValueError as error:
        raise ActaError(tr(f"{path} está dañado ({error}): no se renombra.",
                           f"{path} is damaged ({error}): not renamed.")) from error
    if not isinstance(meta, dict):
        raise ActaError(tr(f"{path} está dañado: no se renombra.", f"{path} is damaged: not renamed."))
    meta["asunto"] = name
    mode = path.stat().st_mode & 0o777
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=folder, prefix=".sesion-",
                                     suffix=".tmp", delete=False) as handle:
        handle.write(json.dumps(meta, ensure_ascii=False, indent=2) + "\n")
        temporary = Path(handle.name)
    try:
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    except OSError:
        temporary.unlink(missing_ok=True)
        raise
    return name


def resolve_folder(cfg: Config, explicit: Optional[str]) -> Path:
    """The folder given by the user, or the most recent session with work left (no transcript,
    no acta, no reunion.m4a or WAV files still there); the live recording is skipped."""
    if explicit:
        folder = Path(explicit).expanduser().resolve()
        read_meta(folder)
        return folder
    active = read_active(cfg)
    live = Path(active["carpeta"]).resolve() if active else None
    pending = []
    if cfg.actas_dir.exists():
        for meta_path in cfg.actas_dir.glob(f"*/{META_FILE}"):
            try:
                meta = read_json(meta_path)
            except (OSError, ValueError):
                continue
            folder = meta_path.parent
            if not isinstance(meta, dict) or folder.resolve() == live:
                continue
            required = "transcripcion.txt" if meta.get("solo_local") else "acta.md"
            audio_left = any((folder / name).exists() for name in AUDIO_FILES)
            if not (folder / required).exists() or audio_left:
                pending.append((str(meta.get("inicio", "")), folder))
    if not pending:
        raise ActaError(tr("No hay ninguna sesión por terminar en ", "There is no session to finish in ")
                        + str(cfg.actas_dir) + ".")
    return max(pending)[1]
