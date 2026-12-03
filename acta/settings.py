"""Shared settings file (~/.config/acta/settings.json, formerly ajustes.json) read by the CLI and the menu bar app.

Precedence for every setting: ACTA_* environment variable > file > default. A broken file
never stops a command: its problems are reported and the defaults are used instead.
"""
from __future__ import annotations

import json
import os
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Dict, List, Mapping, Optional, Tuple

from .config import REPO, ActaError
from .i18n import CHOICES as INTERFACE_CHOICES, tr

ORIGIN_ENV = "entorno"
ORIGIN_FILE = "fichero"
ORIGIN_DEFAULT = "defecto"


def origin_label(origin: str) -> str:
    return {
        ORIGIN_ENV: tr("variable", "variable"),
        ORIGIN_FILE: tr("fichero", "file"),
        ORIGIN_DEFAULT: tr("por defecto", "default"),
    }[origin]


TRUE_WORDS = ("1", "si", "sí", "true", "yes")
FALSE_WORDS = ("0", "no", "false")


def _text(value: Any) -> str:
    if not isinstance(value, str) or not value.strip():
        raise ValueError(tr("debe ser un texto no vacío", "must be non-empty text"))
    return value.strip()


SIMPLE_SOURCES = ("teams", "navegador", "microfono", "sistema")
APP_PREFIX = "app:"


def _source(value: Any) -> str:
    """teams, navegador, microfono, sistema or app:<path to an installed .app>."""
    value = _text(value)
    if value in SIMPLE_SOURCES:
        return value
    if value.startswith(APP_PREFIX):
        bundle = Path(value[len(APP_PREFIX):]).expanduser()
        if bundle.suffix == ".app" and bundle.is_dir():
            return APP_PREFIX + str(bundle)
        raise ValueError(tr(f"no es una app instalada ({bundle})", f"is not an installed app ({bundle})"))
    raise ValueError(tr("debe ser teams, navegador, microfono, sistema o app:<ruta de la .app>",
                        "must be teams, navegador, microfono, sistema or app:<path of the .app>"))


def _prompt_file(value: Any) -> str:
    """Your own minutes prompt: the path of an existing file, or empty for the bundled one."""
    if value is None or (isinstance(value, str) and not value.strip()):
        return ""
    if not isinstance(value, str):
        raise ValueError(tr("debe ser la ruta de un fichero", "must be the path of a file"))
    file = Path(value.strip()).expanduser()
    if not file.is_file():
        raise ValueError(tr(f"no es un fichero ({file})", f"is not a file ({file})"))
    return str(file.resolve())


def _boolean(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, str) and value.strip().lower() in TRUE_WORDS + FALSE_WORDS:
        return value.strip().lower() in TRUE_WORDS
    raise ValueError(tr("debe ser sí o no", "must be yes or no"))


ACTA_LANGUAGES = ("es", "en")
SPOKEN_LANGUAGES = ACTA_LANGUAGES + ("auto",)  # auto = whisper detects the language


def _acta_language(value: Any) -> str:
    """Language the acta is written in: es or en."""
    if isinstance(value, str) and value.strip().lower() in ACTA_LANGUAGES:
        return value.strip().lower()
    raise ValueError(tr("debe ser es o en", "must be es or en"))


def _spoken_language(value: Any) -> str:
    """Language spoken in the meeting (whisper -l): es, en or auto."""
    if isinstance(value, str) and value.strip().lower() in SPOKEN_LANGUAGES:
        return value.strip().lower()
    raise ValueError(tr("debe ser es, en o auto", "must be es, en or auto"))


def _interface_language(value: Any) -> str:
    """Language of the interface: sistema (follow the system), es or en."""
    if isinstance(value, str) and value.strip().lower() in INTERFACE_CHOICES:
        return value.strip().lower()
    raise ValueError(tr("debe ser sistema, es o en", "must be sistema, es or en"))


@dataclass(frozen=True)
class Setting:
    key: str
    variable: str
    default: Any
    parse: Callable[[Any], Any]
    legacy: Optional[str] = None  # older variable still honoured when `variable` is unset
    former_key: Optional[str] = None  # Spanish key of older versions, still read from the file


SETTINGS: Tuple[Setting, ...] = (
    Setting("source", "ACTA_FUENTE", "teams", _source, legacy="ACTA_TAP", former_key="fuente"),
    Setting("microphone", "ACTA_MIC", "default", _text, former_key="microfono"),
    Setting("claude_model", "ACTA_CLAUDE_MODEL", "opus", _text, former_key="modelo_claude"),
    Setting("tone", "ACTA_TONO", True, _boolean, former_key="tono"),
    Setting("spoken_language", "ACTA_IDIOMA_HABLADO", "es", _spoken_language, former_key="idioma_hablado"),
    Setting("minutes_language", "ACTA_IDIOMA_ACTA", "es", _acta_language, former_key="idioma_acta"),
    Setting("interface_language", "ACTA_INTERFAZ", "sistema", _interface_language, former_key="idioma_interfaz"),
    Setting("prompt", "ACTA_PROMPT", "", _prompt_file),
)
BY_KEY = {setting.key: setting for setting in SETTINGS}
# Older Spanish key -> its English key: read from the file and accepted by `--poner`.
FORMER_KEYS = {setting.former_key: setting.key for setting in SETTINGS if setting.former_key}
# Keys of older versions, ignored without a warning (audio retention went with validation).
LEGACY_KEYS = ("audio_dias", "analisis_n", "analisis_simultaneos", "analisis_web")


@dataclass(frozen=True)
class Effective:
    values: Dict[str, Any]
    origins: Dict[str, str]
    variables: Dict[str, str]
    path: Path
    problems: List[str]

    @property
    def error(self) -> Optional[str]:
        if not self.problems:
            return None
        return (tr(f"Problemas en {self.path}: ", f"Problems in {self.path}: ") + "; ".join(self.problems)
                + tr(". Se usan los valores por defecto.", ". The default values are used."))


def path(env: Mapping[str, str]) -> Path:
    home = env.get("HOME") or str(Path.home())
    file = Path(home).expanduser() / ".config" / "acta" / "settings.json"
    older = file.with_name("ajustes.json")  # its name until settings.json
    if older.exists() and not file.exists():
        try:
            older.rename(file)
        except OSError:
            if not file.exists():  # another acta may have renamed it first
                return older
    return file


def _read_file(file: Path) -> Tuple[Dict[str, Any], List[str]]:
    if not file.exists():
        return {}, []
    try:
        data = json.loads(file.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, ValueError) as error:
        return {}, [tr(f"no se puede leer ({error})", f"cannot be read ({error})")]
    if not isinstance(data, dict):
        return {}, [tr("debe ser un objeto JSON", "must be a JSON object")]
    return data, []


def resolve(env: Mapping[str, str]) -> Effective:
    """Values with their origin. Environment values are kept raw: config.py validates them as before."""
    file = path(env)
    data, problems = _read_file(file)
    for key in data:
        if key not in BY_KEY and key not in FORMER_KEYS and key not in LEGACY_KEYS:
            problems.append(tr(f"clave desconocida '{key}'", f"unknown key '{key}'"))
    values: Dict[str, Any] = {}
    origins: Dict[str, str] = {}
    variables: Dict[str, str] = {}
    for setting in SETTINGS:
        variables[setting.key] = setting.variable
        names = [setting.variable] + ([setting.legacy] if setting.legacy else [])
        name = next((name for name in names if name in env), None)
        if name:
            values[setting.key], origins[setting.key] = env[name], ORIGIN_ENV
            variables[setting.key] = name
            continue
        stored = setting.key if setting.key in data else setting.former_key
        if stored in data:
            try:
                values[setting.key] = setting.parse(data[stored])
                origins[setting.key] = ORIGIN_FILE
                continue
            except ValueError as error:
                problems.append(f"'{stored}' {error}")
        values[setting.key], origins[setting.key] = setting.default, ORIGIN_DEFAULT
    return Effective(values, origins, variables, file, problems)


def display_value(setting: Setting, raw: Any) -> Any:
    """Typed value for `acta ajustes`; an invalid environment value is shown as written."""
    try:
        return setting.parse(raw)
    except ValueError:
        return raw


def put(env: Mapping[str, str], assignment: str) -> Tuple[str, Any]:
    """Validates `clave=valor` and writes it atomically, keeping the other keys."""
    key, sep, raw = assignment.partition("=")
    key = FORMER_KEYS.get(key.strip(), key.strip())
    if not sep:
        raise ActaError(tr(f"Usa clave=valor, por ejemplo tone=no (recibido '{assignment}').",
                           f"Use key=value, for example tone=no (received '{assignment}')."))
    if key not in BY_KEY:
        raise ActaError(tr(f"Clave desconocida '{key}'. Claves válidas: {', '.join(BY_KEY)}.",
                           f"Unknown key '{key}'. Valid keys: {', '.join(BY_KEY)}."))
    try:
        value = BY_KEY[key].parse(raw)
    except ValueError as error:
        raise ActaError(f"'{key}' {error}.") from None
    file = path(env)
    data, problems = _read_file(file)
    if problems:
        raise ActaError(tr(f"No se puede actualizar {file}: {problems[0]}. Corrígelo o bórralo.",
                           f"Cannot update {file}: {problems[0]}. Fix it or delete it."))
    for former, current in FORMER_KEYS.items():  # every older Spanish key becomes its English one
        if former in data:
            stored = data.pop(former)
            data.setdefault(current, stored)
    if value == "":
        data.pop(key, None)  # an empty prompt means the default: nothing to store
    else:
        data[key] = value
    file.parent.mkdir(parents=True, exist_ok=True)
    handle, temp = tempfile.mkstemp(dir=file.parent, prefix=".settings-", suffix=".json")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as out:
            json.dump(data, out, ensure_ascii=False, indent=2)
            out.write("\n")
        os.replace(temp, file)
    except BaseException:
        Path(temp).unlink(missing_ok=True)
        raise
    return key, value


def managed_prompt(env: Mapping[str, str], language: str) -> Path:
    """The copy of the bundled prompt the user edits, next to settings.json."""
    name = "prompt-acta.en.md" if language == "en" else "prompt-acta.md"
    return path(env).parent / name


def edit_prompt(env: Mapping[str, str], current: str, language: str) -> Path:
    """The prompt file to open for editing: the one in use, or a copy of the bundled prompt
    for `language`, created once and selected so the minutes use it."""
    if current:
        return Path(current).expanduser()
    copy = managed_prompt(env, language)
    if not copy.exists():
        copy.parent.mkdir(parents=True, exist_ok=True)
        copy.write_text((REPO / copy.name).read_text(encoding="utf-8"), encoding="utf-8")
    put(env, f"prompt={copy}")
    return copy


def reset_prompt(env: Mapping[str, str]) -> None:
    """Back to the bundled prompt: deletes the edited copies, never a file the user chose."""
    put(env, "prompt=")
    for language in ACTA_LANGUAGES:
        managed_prompt(env, language).unlink(missing_ok=True)
