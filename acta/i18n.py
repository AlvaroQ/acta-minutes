"""Interface language: every user-facing text sits next to its code as tr("texto", "text").

The language comes from the `interface_language` setting (sistema | es | en); `sistema` follows the
system locale (English when LC_ALL, else LC_MESSAGES, else LANG starts with "en", otherwise
Spanish). The acta itself is written in `minutes_language`, which this module never touches.
Until `configure` runs, texts are Spanish, so library callers and tests see the original output.
"""
from __future__ import annotations

from typing import Mapping

SYSTEM = "sistema"
CHOICES = (SYSTEM, "es", "en")

_language = "es"


def system_language(env: Mapping[str, str]) -> str:
    """English when the first non-empty LC_ALL / LC_MESSAGES / LANG starts with "en", else Spanish."""
    for name in ("LC_ALL", "LC_MESSAGES", "LANG"):
        value = env.get(name)
        if value:
            return "en" if value.lower().startswith("en") else "es"
    return "es"


def resolve(env: Mapping[str, str]) -> str:
    """es or en for this environment: ACTA_INTERFAZ > settings file > sistema."""
    from . import settings  # settings imports tr from this module

    raw = settings.resolve(env).values["interface_language"]
    value = raw.strip().lower() if isinstance(raw, str) else SYSTEM
    return value if value in ("es", "en") else system_language(env)


def configure(env: Mapping[str, str]) -> str:
    global _language
    _language = resolve(env)
    return _language


def current() -> str:
    return _language


def tr(es: str, en: str) -> str:
    return en if _language == "en" else es
