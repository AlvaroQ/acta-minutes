"""Command line: acta start "asunto" / stop / status / pendientes / sesiones / procesar / borrar / renombrar."""
from __future__ import annotations

import argparse
import dataclasses
import datetime
import fcntl
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import List, Optional

from . import archive, capture, config, i18n, minutes, session, settings, transcript
from .config import REPO, ActaError, Config
from .i18n import tr


def no_recording() -> str:
    return tr("No hay ninguna grabación en curso.", "There is no recording in progress.")


EPILOG_ES = """\
Códigos de salida: 0 correcto · 1 estado no válido · 2 uso incorrecto ·
3 fallo de captura · 4 fallo de transcripción · 5 fallo al redactar el acta.

Variables de entorno:
  ACTA_DIR           carpeta de actas (por defecto ~/Actas)
  ACTA_MODELS_DIR    carpeta de modelos (por defecto ~/whisper-models)
  ACTA_MODEL         modelo de Whisper (por defecto ggml-large-v3-turbo.bin)
  ACTA_GLOSARIO      glosario para --prompt (por defecto ~/Actas/glosario.txt)
  ACTA_MIC           parte del nombre del micrófono (por defecto el del sistema)
  ACTA_FUENTE        fuente de captura: teams, navegador, microfono, sistema o
                     app:<ruta .app> (por defecto teams; --fuente manda)
  ACTA_TAP           teams o sistema (variable antigua; ACTA_FUENTE manda)
  ACTA_PROBAR_S      segundos de grabación de acta probar (por defecto 8)
  ACTA_ABRIR=0       no abrir acta.md al terminar
  ACTA_NOTIFICAR=0   sin notificaciones del vigilante de niveles
  ACTA_CLAUDE_MODEL  modelo de Claude para el acta (por defecto opus)
  ACTA_CLAUDE_TIMEOUT  segundos máximos de espera a claude (por defecto 900)
  ACTA_PROMPT        fichero con tus instrucciones para el acta, en lugar de
                     prompt-acta.md (sirve para cualquier idioma; ajuste prompt)
  ACTA_TONO=0        sin el tono al empezar y al terminar una grabación
  ACTA_IDIOMA_HABLADO  idioma hablado (whisper -l): es, en o auto (por defecto es; --hablado manda)
  ACTA_IDIOMA_ACTA     idioma del acta: es o en (por defecto es; --idioma-acta manda)
  ACTA_INTERFAZ        idioma de la interfaz: sistema, es o en (por defecto sistema)

Ajustes guardados: ~/.config/acta/settings.json (acta ajustes los muestra y
acta ajustes --poner clave=valor los cambia). Una variable de entorno manda
sobre el fichero.
"""

EPILOG_EN = """\
Exit codes: 0 success · 1 invalid state · 2 incorrect usage ·
3 capture failure · 4 transcription failure · 5 failure writing the minutes.

Environment variables:
  ACTA_DIR           folder of the actas (default ~/Actas)
  ACTA_MODELS_DIR    folder of the models (default ~/whisper-models)
  ACTA_MODEL         Whisper model (default ggml-large-v3-turbo.bin)
  ACTA_GLOSARIO      glossary for --prompt (default ~/Actas/glosario.txt)
  ACTA_MIC           part of the microphone name (default the system one)
  ACTA_FUENTE        capture source: teams, navegador, microfono, sistema or
                     app:<path .app> (default teams; --fuente wins)
  ACTA_TAP           teams or sistema (old variable; ACTA_FUENTE wins)
  ACTA_PROBAR_S      seconds recorded by acta probar (default 8)
  ACTA_ABRIR=0       do not open acta.md when done
  ACTA_NOTIFICAR=0   no notifications from the level watcher
  ACTA_CLAUDE_MODEL  Claude model for the acta (default opus)
  ACTA_CLAUDE_TIMEOUT  maximum seconds to wait for claude (default 900)
  ACTA_PROMPT        file with your own instructions for the acta, instead of
                     prompt-acta.md (used for every language; setting prompt)
  ACTA_TONO=0        no tone when a recording starts and stops
  ACTA_IDIOMA_HABLADO  spoken language (whisper -l): es, en or auto (default es; --hablado wins)
  ACTA_IDIOMA_ACTA     language of the acta: es or en (default es; --idioma-acta wins)
  ACTA_INTERFAZ        interface language: sistema, es or en (default sistema)

Saved settings: ~/.config/acta/settings.json (acta ajustes shows them and
acta ajustes --poner key=value changes them). An environment variable wins
over the file.
"""


def _now() -> str:
    return datetime.datetime.now().isoformat()


def _warn(messages: List[str]) -> None:
    for message in messages:
        print(message, file=sys.stderr)


def _inside_actas(cfg: Config, folder: Path) -> bool:
    return cfg.actas_dir.resolve() in folder.resolve().parents


def _refuse_if_recording(cfg: Config, folder: Path) -> None:
    active = session.read_active(cfg)
    # Resolve both sides: the same folder can be named through a symlink (/tmp, a linked ~/Actas).
    if active and Path(active["carpeta"]).resolve() == folder.resolve():
        raise ActaError(tr("Esa sesión sigue grabando. Termínala antes con: acta stop",
                           "That session is still recording. Finish it first with: acta stop"))


def _build_archive(cfg: Config, folder: Path) -> None:
    """reunion.m4a, the audio kept forever; a failure only warns (and the WAVs stay)."""
    if (folder / archive.ARCHIVE_FILE).exists() or not archive.can_build(folder):
        return
    try:
        archive.build(cfg, folder)
    except ActaError as error:
        _warn([tr(f"Aviso: no se pudo crear {archive.ARCHIVE_FILE}; reintenta con: acta procesar\n{error}",
                  f"Warning: could not create {archive.ARCHIVE_FILE}; retry with: acta procesar\n{error}")])


TONES = {"start": "/System/Library/Sounds/Glass.aiff", "stop": "/System/Library/Sounds/Bottle.aiff"}


def _tone(cfg: Config, which: str) -> None:
    """Plays on this Mac's output only, in the background: the call never gets it (its taps never
    include acta), though a microphone near open speakers can."""
    player = shutil.which("afplay")
    if not cfg.tone or not player:
        return
    subprocess.Popen(
        [player, TONES[which]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL, start_new_session=True,
    )


def _clean_audio(folder: Path, meta: dict) -> None:
    deleted = archive.cleanup(folder, meta)
    if deleted:
        print(tr(f"Audio original borrado ({', '.join(deleted)}); se conserva {archive.ARCHIVE_FILE}.",
                 f"Original audio deleted ({', '.join(deleted)}); {archive.ARCHIVE_FILE} is kept."))


def _process(cfg: Config, folder: Path) -> int:
    """Runs whatever is still missing: transcript, then reunion.m4a, then the minutes."""
    meta = session.read_meta(folder)
    if not (folder / "transcripcion.txt").exists():
        print(tr("Transcribiendo en local con whisper-cli…", "Transcribing locally with whisper-cli…"))
        _warn(transcript.transcribe(cfg, folder))
    print(tr("Transcripción: ", "Transcript: ") + str(folder / "transcripcion.txt"))
    _build_archive(cfg, folder)
    if meta.get("solo_local"):
        print(tr("Modo solo local: no se envía nada a Claude. Redacta el acta a mano si la necesitas.",
                 "Local-only mode: nothing is sent to Claude. Write the minutes by hand if you need them."))
        _clean_audio(folder, meta)
        return 0
    minutes_path = folder / "acta.md"
    if not minutes_path.exists():
        print(tr("Redactando el acta con Claude (solo se envía el texto de la transcripción)…",
                 "Writing the minutes with Claude (only the transcript text is sent)…"))
        minutes.write_minutes(cfg, folder)
    print(tr("Acta: ", "Minutes: ") + str(minutes_path))
    _clean_audio(folder, meta)
    opener = shutil.which("open")
    if cfg.open_minutes and opener:
        subprocess.run([opener, str(minutes_path)], check=False)
    return 0


def _with_source(cfg: Config, args: argparse.Namespace) -> Config:
    """`--fuente` wins over ACTA_FUENTE, ACTA_TAP and the settings file."""
    if not getattr(args, "fuente", None):
        return cfg
    try:
        source = settings.BY_KEY["source"].parse(args.fuente)
    except ValueError as error:
        raise ActaError(tr(f"La fuente '{args.fuente}' {error}.", f"The source '{args.fuente}' {error}.")) from None
    return dataclasses.replace(cfg, tap_mode=source)


def _with_languages(cfg: Config, args: argparse.Namespace) -> Config:
    """`--hablado` and `--idioma-acta` win over ACTA_IDIOMA_HABLADO / ACTA_IDIOMA_ACTA and the file."""
    changes = {}
    for flag, key, field in (("hablado", "spoken_language", "spoken_language"),
                             ("idioma_acta", "minutes_language", "acta_language")):
        value = getattr(args, flag, None)
        if not value:
            continue
        try:
            changes[field] = settings.BY_KEY[key].parse(value)
        except ValueError as error:
            option = flag.replace("_", "-")
            raise ActaError(tr(f"El idioma '{value}' de --{option} {error}.",
                               f"The language '{value}' of --{option} {error}.")) from None
    return dataclasses.replace(cfg, **changes)


def cmd_start(cfg: Config, args: argparse.Namespace) -> int:
    cfg = _with_languages(_with_source(cfg, args), args)
    # Two `acta start` at once would both see no active session and orphan one recording.
    cfg.actas_dir.mkdir(parents=True, exist_ok=True)
    with open(cfg.actas_dir / ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        return _start_locked(cfg, args)


def _start_locked(cfg: Config, args: argparse.Namespace) -> int:
    active = session.read_active(cfg)
    if active:
        raise ActaError(
            tr(f"Ya hay una grabación en curso en {active['carpeta']}.\n"
               "Termínala con: acta stop (o acta stop --descartar)",
               f"A recording is already in progress in {active['carpeta']}.\n"
               "Finish it with: acta stop (or acta stop --descartar)")
        )
    folder = session.create_folder(cfg, args.asunto)
    session.write_json(
        folder / session.META_FILE,
        {
            "asunto": args.asunto, "inicio": _now(), "solo_local": args.solo_local,
            "fuente": cfg.tap_mode, "idioma_hablado": cfg.spoken_language, "idioma_acta": cfg.acta_language,
        },
    )
    try:
        mic, tap, warnings = capture.start(cfg, folder)
    except ActaError:
        shutil.rmtree(folder, ignore_errors=True)
        raise
    session.write_active(cfg, {"carpeta": str(folder), "mic": mic, "tap": tap})
    if cfg.watch_after > 0:
        subprocess.Popen(
            [sys.executable, str(REPO / "bin" / "acta"), "_vigilar", str(folder)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    _tone(cfg, "start")
    _warn(warnings)
    print(tr(f"Grabando «{args.asunto}» en {folder}", f"Recording «{args.asunto}» in {folder}"))
    if args.solo_local:
        print(tr("Modo solo local: no se enviará nada a Claude.", "Local-only mode: nothing will be sent to Claude."))
    print(tr("Para terminar: acta stop", "To finish: acta stop"))
    return 0


def cmd_stop(cfg: Config, args: argparse.Namespace) -> int:
    active = session.read_active(cfg)
    if not active:
        raise ActaError(no_recording())
    folder = Path(active["carpeta"])
    source = _meta_source(folder)
    for label, recorder in ((tr("micrófono", "microphone"), active["mic"]),
                            (f"audio {capture.of_tap(source)}", active["tap"])):
        if recorder is None:  # «Solo micrófono» has no tap
            continue
        if not capture.is_running(recorder):
            _warn([tr(f"Aviso: el grabador de {label} ya no estaba activo; la pista puede estar incompleta.",
                      f"Warning: the {label} recorder was no longer running; the track may be incomplete.")])
        capture.stop(recorder)
    session.clear_active(cfg)
    _tone(cfg, "stop")

    if args.descartar:
        if not _inside_actas(cfg, folder):
            raise ActaError(tr(
                f"Grabación detenida, pero {folder} no está dentro de {cfg.actas_dir}: no se borra.",
                f"Recording stopped, but {folder} is not inside {cfg.actas_dir}: it is not deleted."))
        shutil.rmtree(folder, ignore_errors=True)
        print(tr(f"Grabación descartada: se ha borrado {folder}", f"Recording discarded: {folder} was deleted"))
        return 0
    if not folder.exists():
        raise ActaError(tr(f"La carpeta de la sesión ya no existe: {folder}", f"The session folder no longer exists: {folder}"))
    changes = {"fin": _now()}
    if args.solo_local:
        changes["solo_local"] = True
    session.update_meta(folder, **changes)
    return _process(cfg, folder)


TRACKS = (("yo", "mic", "yo.pcm"), ("otros", "tap", "otros.pcm"))


def _track_label(key: str, source: Optional[str]) -> str:
    if key == "yo":
        return tr("yo (micrófono)", "me (microphone)")
    return tr(f"otros ({capture.tap_name(source)})", f"others ({capture.tap_name(source)})")


def _meta_source(folder: Path) -> Optional[str]:
    """The capture source recorded in sesion.json (None for sessions from before sources)."""
    try:
        source = session.read_json(folder / session.META_FILE).get("fuente")
    except (OSError, ValueError, AttributeError):
        return None
    return source if isinstance(source, str) else None


def _print_json(data: object) -> None:
    print(json.dumps(data, ensure_ascii=False))


def cmd_status(cfg: Config, args: argparse.Namespace) -> int:
    active = session.read_active(cfg)
    if not active:
        if args.json:
            _print_json({"grabando": False})
        else:
            print(no_recording())
        return 0
    folder = Path(active["carpeta"])
    meta = session.read_meta(folder)
    recorded = [track for track in TRACKS if active.get(track[1]) is not None]
    tracks = {
        key: {
            "activo": capture.is_running(active[recorder]),
            "nivel": capture.peak(folder / name, tail_seconds=5),
        }
        for key, recorder, name in recorded
    }
    if args.json:
        data = {
            "grabando": True,
            "asunto": meta["asunto"],
            "inicio": meta["inicio"],
            "carpeta": str(folder),
            "solo_local": bool(meta.get("solo_local")),
            "pistas": tracks,
        }
        if meta.get("fuente"):
            data["fuente"] = meta["fuente"]
        _print_json(data)
        return 0
    print(tr(f"Grabando «{meta['asunto']}» desde {meta['inicio'][11:16]} en {folder}",
             f"Recording «{meta['asunto']}» since {meta['inicio'][11:16]} in {folder}"))
    for key, _, _ in recorded:
        label = _track_label(key, meta.get("fuente"))
        running = tr("activo", "active") if tracks[key]["activo"] else tr("DETENIDO", "STOPPED")
        level = tracks[key]["nivel"]
        silent = tr(" (silencio)", " (silent)") if level == 0 else ""
        print(tr(f"  {label}: {running}, nivel máximo de los últimos 5 s: {level}{silent}",
                 f"  {label}: {running}, peak level of the last 5 s: {level}{silent}"))
    return 0


def _pending_sessions(cfg: Config) -> List[dict]:
    """Half-processed sessions (and the live one), newest first: no transcript, or no acta when
    not solo local. Folders with unreadable metadata are skipped."""
    return [
        {key: value for key, value in entry.items() if key not in ("audio", "fuente")}
        for entry in _sessions(cfg)
        if entry["grabando"] or not entry["transcripcion"] or not (entry["acta"] or entry["solo_local"])
    ]


def _sessions(cfg: Config) -> List[dict]:
    """Every session, newest first."""
    active = session.read_active(cfg)
    live = Path(active["carpeta"]).resolve() if active else None
    sessions = []
    if cfg.actas_dir.exists():
        for meta_path in cfg.actas_dir.glob(f"*/{session.META_FILE}"):
            try:
                meta = session.read_json(meta_path)
            except (OSError, ValueError):
                continue
            if not isinstance(meta, dict):
                continue
            folder = meta_path.parent
            entry = {
                "carpeta": str(folder),
                "asunto": str(meta.get("asunto") or folder.name),
                "inicio": str(meta.get("inicio") or ""),
                "solo_local": bool(meta.get("solo_local")),
                "grabando": folder.resolve() == live,
                "transcripcion": (folder / "transcripcion.txt").exists(),
                "acta": (folder / "acta.md").exists(),
            }
            if "fin" in meta:
                entry["fin"] = meta["fin"]
            if meta.get("fuente"):
                entry["fuente"] = str(meta["fuente"])
            entry["audio"] = any(
                (folder / name).exists() for name in (*session.AUDIO_FILES, archive.ARCHIVE_FILE)
            )
            sessions.append(entry)
    return sorted(sessions, key=lambda entry: entry["inicio"], reverse=True)


def _pending_state(entry: dict) -> str:
    if entry["grabando"]:
        return tr("grabando", "recording")
    if entry["acta"]:
        return tr("acta lista", "minutes ready")
    if entry["transcripcion"]:
        if entry["solo_local"]:
            return tr("transcrita, solo local", "transcribed, local only")
        return tr("transcrita, falta el acta", "transcribed, minutes missing")
    return tr("sin transcribir", "not transcribed")


def cmd_pendientes(cfg: Config, args: argparse.Namespace) -> int:
    sessions = _pending_sessions(cfg)
    if args.json:
        _print_json(sessions)
        return 0
    if not sessions:
        print(tr("No hay sesiones por terminar.", "There are no sessions to finish."))
        return 0
    for entry in sessions:
        print(f"{Path(entry['carpeta']).name}  «{entry['asunto']}»  {_pending_state(entry)}")
    return 0


def cmd_sesiones(cfg: Config, args: argparse.Namespace) -> int:
    sessions = _sessions(cfg)
    if args.json:
        _print_json(sessions)
        return 0
    if not sessions:
        print(tr("No hay sesiones.", "There are no sessions."))
        return 0
    for entry in sessions:
        print(f"{Path(entry['carpeta']).name}  «{entry['asunto']}»  {_pending_state(entry)}")
    return 0


def cmd_borrar(cfg: Config, args: argparse.Namespace) -> int:
    """Moves one session folder to the macOS Trash (recoverable), never the live recording."""
    folder = Path(args.carpeta).expanduser()
    # Resolved, so a symlink cannot smuggle in a folder from elsewhere; only direct children qualify.
    if folder.resolve().parent != cfg.actas_dir.resolve():
        raise ActaError(tr(f"{folder} no está dentro de {cfg.actas_dir}: no se mueve a la Papelera.",
                           f"{folder} is not inside {cfg.actas_dir}: it is not moved to the Trash."))
    session.read_meta(folder)
    _refuse_if_recording(cfg, folder)
    # The real folder, so a symlink inside ACTA_DIR does not trash only the link.
    folder = folder.resolve()
    result = subprocess.run(
        [cfg.tool("trash"), str(folder)], stdin=subprocess.DEVNULL, capture_output=True, text=True
    )
    if result.returncode != 0:
        raise ActaError(
            tr(f"No se pudo mover {folder} a la Papelera.", f"Could not move {folder} to the Trash.")
            + f"\n{result.stderr.strip()[-600:]}"
        )
    print(tr(f"Movida a la Papelera: {folder}", f"Moved to the Trash: {folder}"))
    return 0


def cmd_renombrar(cfg: Config, args: argparse.Namespace) -> int:
    """Changes the subject shown for a session; the folder and acta.md stay as they are."""
    folder = Path(args.carpeta).expanduser()
    if folder.resolve().parent != cfg.actas_dir.resolve():
        raise ActaError(tr(f"{folder} no está dentro de {cfg.actas_dir}: no se renombra.",
                           f"{folder} is not inside {cfg.actas_dir}: it is not renamed."))
    _refuse_if_recording(cfg, folder)
    name = session.rename(folder.resolve(), args.nombre)
    print(tr(f"Renombrada: {name}", f"Renamed: {name}"))
    return 0


def cmd_probar(cfg: Config, args: argparse.Namespace) -> int:
    """Pre-meeting check: both recorders for a few seconds, models and claude present."""
    cfg = _with_source(cfg, args)
    if session.read_active(cfg):
        raise ActaError(tr("Hay una grabación en curso: no se puede probar ahora.",
                           "A recording is in progress: it cannot be tested now."))
    print(tr(f"Habla durante {cfg.check_seconds:g} s para comprobar el micrófono…",
             f"Speak for {cfg.check_seconds:g} s to check the microphone…"))
    folder = Path(tempfile.mkdtemp(prefix="acta-probar-"))
    try:
        mic, tap, warnings = capture.start(cfg, folder)
        time.sleep(cfg.check_seconds)
        capture.stop(mic)
        capture.stop(tap)
        yo = capture.peak(folder / "yo.pcm")
        otros = capture.peak(folder / "otros.pcm")
    finally:
        shutil.rmtree(folder, ignore_errors=True)

    codes = []
    for warning in warnings:
        print(warning)
    if yo:
        print(tr(f"Micrófono (yo): con señal (nivel máximo {yo})", f"Microphone (me): signal present (peak level {yo})"))
    else:
        print(tr("Micrófono (yo): EN SILENCIO. Revisa que no esté silenciado, el micrófono "
                 "elegido (ACTA_MIC) y el permiso de micrófono.",
                 "Microphone (me): SILENT. Check that it is not muted, the chosen microphone "
                 "(ACTA_MIC) and the microphone permission."))
        codes.append(config.EXIT_CAPTURE)
    if tap is None:
        print(tr(f"Audio de otros: no se graba (fuente {capture.source_name(cfg.tap_mode)}).",
                 f"Audio of others: not recorded (source {capture.source_name(cfg.tap_mode)})."))
    elif otros:
        print(tr(f"Audio {capture.of_tap(cfg.tap_mode)} (otros): con señal (nivel máximo {otros})",
                 f"Audio {capture.of_tap(cfg.tap_mode)} (others): signal present (peak level {otros})"))
    else:
        print(tr(f"Audio {capture.of_tap(cfg.tap_mode)} (otros): en silencio (normal si todavía no habla nadie).",
                 f"Audio {capture.of_tap(cfg.tap_mode)} (others): silent (normal if nobody has spoken yet)."))
    for model in (cfg.model, cfg.vad_model):
        if model.exists():
            print(tr(f"Modelo: {model.name}", f"Model: {model.name}"))
        else:
            print(tr(f"Falta el modelo {model}.", f"The model {model} is missing."))
            codes.append(config.EXIT_TRANSCRIPT)
    if shutil.which("claude"):
        print(tr("claude: disponible", "claude: available"))
    else:
        print(tr("claude: no encontrado; solo podrás usar --solo-local.", "claude: not found; you will only be able to use --solo-local."))
        codes.append(config.EXIT_MINUTES)
    if codes:
        return min(codes)
    print(tr("Todo listo. Empieza con: acta start \"asunto\"", "All set. Start with: acta start \"subject\""))
    return 0


def cmd_procesar(cfg: Config, args: argparse.Namespace) -> int:
    folder = session.resolve_folder(cfg, args.carpeta)
    _refuse_if_recording(cfg, folder)
    return _process(cfg, folder)


def cmd_fuentes(cfg: Config, args: argparse.Namespace) -> int:
    """Capture sources for the «Grabar con» menu; app:<path> sources come from a file picker."""
    browsers = [path.stem for path in capture.installed_browsers()]
    items = [
        {"id": "teams", "nombre": capture.source_name("teams", translate=False)},
        {"id": "navegador", "nombre": capture.source_name("navegador", translate=False), "apps": browsers},
        {"id": "microfono", "nombre": capture.source_name("microfono", translate=False)},
        {"id": "sistema", "nombre": capture.source_name("sistema", translate=False)},
    ]
    default = {"id": cfg.tap_mode, "nombre": capture.source_name(cfg.tap_mode, translate=False)}
    if args.json:
        _print_json({"fuentes": items, "predeterminada": cfg.tap_mode, "predeterminada_nombre": default["nombre"]})
        return 0
    for item in items:
        mark = "*" if item["id"] == cfg.tap_mode else " "
        extra = f" ({', '.join(item['apps'])})" if item.get("apps") else ""
        print(f"{mark} {item['id']:<10} {capture.source_name(item['id'])}{extra}")
    if cfg.tap_mode.startswith("app:"):
        print(f"* {cfg.tap_mode}")
    print(tr("También: --fuente app:/Applications/<App>.app", "Also: --fuente app:/Applications/<App>.app"))
    return 0


def cmd_ajustes(cfg: Config, args: argparse.Namespace) -> int:
    env = os.environ
    if args.editar_prompt:
        print(settings.edit_prompt(env, cfg.settings.values["prompt"], cfg.acta_language))
        return 0
    if args.restablecer_prompt:
        settings.reset_prompt(env)
        print(tr("Restablecido: el acta usa de nuevo prompt-acta.md.", "Reset: the minutes use prompt-acta.md again."))
        return 0
    if args.poner:
        key, value = settings.put(env, args.poner)
        print(tr(f"Guardado {key} = {_setting_text(value)} en {settings.path(env)}",
                 f"Saved {key} = {_setting_text(value)} in {settings.path(env)}"))
        setting = settings.BY_KEY[key]
        for name in filter(None, (setting.variable, setting.legacy)):
            if name in env:
                print(tr(f"Aviso: la variable {name} manda sobre este ajuste.",
                      f"Warning: the variable {name} takes precedence over this setting."))
                break
        return 0
    effective = cfg.settings
    rows = {
        setting.key: {
            "valor": settings.display_value(setting, effective.values[setting.key]),
            "origen": effective.origins[setting.key],
            "variable": effective.variables[setting.key],
        }
        for setting in settings.SETTINGS
    }
    if args.json:
        print(json.dumps(
            {"fichero": str(effective.path), "error": effective.error, "ajustes": rows},
            ensure_ascii=False,
        ))
    else:
        print(tr(f"Ajustes ({effective.path}):", f"Settings ({effective.path}):"))
        for key, row in rows.items():
            label = settings.origin_label(row["origen"])
            if row["origen"] == settings.ORIGIN_ENV:
                label += f" {row['variable']}"
            text = _setting_text(row["valor"]) or "prompt-acta.md"  # only `prompt` can be empty
            print(f"  {key:<21} {text} ({label})")
    if effective.error:
        print(effective.error, file=sys.stderr)
        return 1
    return 0


def _setting_text(value: object) -> str:
    if isinstance(value, bool):
        return tr("sí", "yes") if value else tr("no", "no")
    return str(value)


def cmd_vigilar(cfg: Config, args: argparse.Namespace) -> int:
    """Level check some seconds into the recording (launched detached by `start`)."""
    folder = Path(args.carpeta)
    time.sleep(cfg.watch_after)
    active = session.read_active(cfg)
    if not active or Path(active["carpeta"]) != folder:
        return 0
    problems = []
    if not capture.is_running(active["mic"]):
        problems.append(tr("El grabador del micrófono (yo) se ha detenido.", "The microphone (me) recorder has stopped."))
    elif capture.peak(folder / "yo.pcm", tail_seconds=10) == 0:
        problems.append(tr(
            "La pista del micrófono (yo) está en silencio: revisa que no esté silenciado "
            "y el permiso de micrófono.",
            "The microphone (me) track is silent: check that it is not muted "
            "and the microphone permission."
        ))
    if active["tap"] is None:
        pass  # «Solo micrófono»: there is no second track to check
    elif not capture.is_running(active["tap"]):
        tap = capture.of_tap(_meta_source(folder))
        problems.append(tr(f"El grabador {tap} (otros) se ha detenido.", f"The recorder {tap} (others) has stopped."))
    elif capture.peak(folder / "otros.pcm", tail_seconds=10) == 0:
        tap = capture.of_tap(_meta_source(folder))
        problems.append(tr(
            f"La pista {tap} (otros) está en silencio. Si ya ha hablado alguien, "
            "revisa el permiso de grabación de audio del sistema.",
            f"The track {tap} (others) is silent. If someone has already spoken, "
            "check the system audio recording permission."
        ))
    if not problems:
        return 0
    with open(folder / "avisos.log", "a", encoding="utf-8") as log:
        log.write("".join(f"{_now()} {problem}\n" for problem in problems))
    notifier = shutil.which("osascript")
    if cfg.notify and notifier:
        text = " ".join(problems).replace('"', "'")
        subprocess.run(
            [notifier, "-e", f'display notification "{text}" with title "{tr("acta: revisa la grabación", "acta: check the recording")}"'],
            check=False,
        )
    return 0


def build_parser() -> argparse.ArgumentParser:
    json_app = tr("salida en JSON (para la app de la barra de menús)", "JSON output (for the menu bar app)")
    source_help = tr("teams, navegador, microfono, sistema o app:<ruta .app> (por defecto el ajuste fuente)",
                     "teams, navegador, microfono, sistema or app:<path .app> (default the fuente setting)")
    parser = argparse.ArgumentParser(
        prog="acta",
        description=tr(
            "Graba una reunión (Teams, el navegador, otra app o solo el micrófono), la transcribe en local con "
            "Whisper y redacta el acta con Claude.",
            "Records a meeting (Teams, the browser, another app or just the microphone), transcribes it locally "
            "with Whisper and writes the minutes with Claude."),
        epilog=tr(EPILOG_ES, EPILOG_EN),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    commands = parser.add_subparsers(
        dest="comando",
        required=True,
        metavar="{probar,start,stop,status,pendientes,sesiones,procesar,borrar,renombrar,ajustes,fuentes}",
    )

    start = commands.add_parser("start", help=tr("empieza a grabar la reunión", "starts recording the meeting"))
    start.add_argument("asunto", help=tr('asunto de la reunión, por ejemplo "Revisión con cliente"',
                                         'subject of the meeting, for example "Client review"'))
    start.add_argument(
        "--solo-local", action="store_true",
        help=tr("reunión sensible: no enviar nada a Claude", "sensitive meeting: send nothing to Claude")
    )
    start.add_argument("--fuente", help=source_help)
    start.add_argument("--hablado", help=tr(
        "es, en o auto: idioma hablado en la reunión, para la transcripción (por defecto el ajuste idioma_hablado)",
        "es, en or auto: language spoken in the meeting, for the transcription (default the idioma_hablado setting)"))
    start.add_argument("--idioma-acta", help=tr(
        "es o en: idioma en que se redacta el acta (por defecto el ajuste idioma_acta)",
        "es or en: language the minutes are written in (default the idioma_acta setting)"))
    start.set_defaults(handler=cmd_start)

    stop = commands.add_parser("stop", help=tr("termina de grabar, transcribe y redacta el acta",
                                               "stops recording, transcribes and writes the minutes"))
    stop.add_argument(
        "--descartar", action="store_true",
        help=tr("borra la grabación sin transcribir nada", "deletes the recording without transcribing anything")
    )
    stop.add_argument(
        "--solo-local", action="store_true",
        help=tr("solo transcribir: no enviar nada a Claude", "only transcribe: send nothing to Claude")
    )
    stop.set_defaults(handler=cmd_stop)

    status = commands.add_parser("status", help=tr("muestra si se está grabando y los niveles",
                                                   "shows whether a recording is in progress and the levels"))
    status.add_argument("--json", action="store_true", help=json_app)
    status.set_defaults(handler=cmd_status)

    pendientes = commands.add_parser("pendientes", help=tr(
        "lista las sesiones a medio procesar (sin transcripción o sin acta)",
        "lists the half-processed sessions (no transcript or no minutes)"))
    pendientes.add_argument("--json", action="store_true", help=json_app)
    pendientes.set_defaults(handler=cmd_pendientes)

    sesiones = commands.add_parser("sesiones", help=tr("lista todas las sesiones (el histórico)",
                                                       "lists every session (the history)"))
    sesiones.add_argument("--json", action="store_true",
                          help=tr("salida en JSON (para la ventana de actas)", "JSON output (for the actas window)"))
    sesiones.set_defaults(handler=cmd_sesiones)

    probar = commands.add_parser(
        "probar", help=tr("comprueba el micrófono, el audio de la reunión y los modelos antes de empezar",
                          "checks the microphone, the meeting audio and the models before starting")
    )
    probar.add_argument("--fuente", help=source_help)
    probar.set_defaults(handler=cmd_probar)

    procesar = commands.add_parser(
        "procesar", help=tr("termina lo que falte (transcripción, reunion.m4a, acta) y borra los WAV sobrantes",
                            "finishes what is missing (transcript, reunion.m4a, minutes) and deletes the leftover WAVs")
    )
    procesar.add_argument("carpeta", nargs="?", help=tr("carpeta de la sesión (por defecto la última por terminar)",
                                                        "session folder (default the last one left to finish)"))
    procesar.set_defaults(handler=cmd_procesar)

    borrar = commands.add_parser("borrar", help=tr("mueve una sesión a la Papelera de macOS",
                                                   "moves a session to the macOS Trash"))
    borrar.add_argument("carpeta", help=tr("carpeta de la sesión", "session folder"))
    borrar.set_defaults(handler=cmd_borrar)

    renombrar = commands.add_parser("renombrar", help=tr("cambia el nombre (asunto) de una sesión",
                                                         "changes the name (subject) of a session"))
    renombrar.add_argument("carpeta", help=tr("carpeta de la sesión", "session folder"))
    renombrar.add_argument("nombre", help=tr("nombre nuevo; la carpeta y acta.md no cambian",
                                             "new name; the folder and acta.md do not change"))
    renombrar.set_defaults(handler=cmd_renombrar)

    ajustes = commands.add_parser(
        "ajustes", help=tr("muestra los ajustes efectivos y de dónde salen, o cambia uno",
                           "shows the effective settings and where they come from, or changes one")
    )
    ajustes.add_argument("--json", action="store_true", help=json_app)
    ajustes.add_argument("--poner", metavar=tr("CLAVE=VALOR", "KEY=VALUE"),
                         help=tr("guarda un ajuste en ~/.config/acta/settings.json",
                                 "saves a setting in ~/.config/acta/settings.json"))
    ajustes.add_argument("--editar-prompt", action="store_true",
                         help=tr("muestra la ruta del prompt para editarlo; la primera vez copia el de acta "
                                 "(según el idioma del acta) a ~/.config/acta y lo selecciona",
                                 "prints the path of the prompt to edit; the first time it copies acta's own "
                                 "(for the language of the minutes) to ~/.config/acta and selects it"))
    ajustes.add_argument("--restablecer-prompt", action="store_true",
                         help=tr("vuelve al prompt de acta y borra la copia editada (no borra un fichero elegido)",
                                 "goes back to acta's own prompt and deletes the edited copy (never a chosen file)"))
    ajustes.set_defaults(handler=cmd_ajustes)

    fuentes = commands.add_parser("fuentes", help=tr("lista las fuentes de captura y la predeterminada",
                                                     "lists the capture sources and the default one"))
    fuentes.add_argument("--json", action="store_true", help=json_app)
    fuentes.set_defaults(handler=cmd_fuentes)

    vigilar = commands.add_parser("_vigilar")
    vigilar.add_argument("carpeta")
    vigilar.set_defaults(handler=cmd_vigilar)
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    i18n.configure(os.environ)  # before the parser: its help texts are built in this language
    args = build_parser().parse_args(argv)
    try:
        cfg = config.load()
        if cfg.settings.error and args.comando not in ("ajustes", "_vigilar"):
            print(tr("Aviso: ", "Warning: ") + cfg.settings.error, file=sys.stderr)
        return args.handler(cfg, args)
    except ActaError as error:
        print(error, file=sys.stderr)
        return error.code
