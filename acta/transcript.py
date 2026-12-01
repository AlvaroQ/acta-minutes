"""From the two recorded tracks to a transcript labelled Yo/Otros with timestamps."""
from __future__ import annotations

import re
import subprocess
import wave
from pathlib import Path
from typing import List

from . import session
from .capture import SAMPLE_RATE, peak
from .config import EXIT_TRANSCRIPT, ActaError, Config
from .i18n import tr



def retry_hint() -> str:
    return tr("El audio se conserva; reintenta con: acta procesar", "The audio is kept; retry with: acta procesar")


# whisper-cli -di labels a segment by the louder stereo channel: 0 = left (yo), 1 = right (otros).
SPEAKERS = {"0": "Yo", "1": "Otros", "?": "?"}


def silence_hint(track: str) -> str:
    return {
        "yo": tr("¿micrófono silenciado o falta el permiso de micrófono?",
                 "microphone muted or microphone permission missing?"),
        "otros": tr("¿no habló nadie o falta el permiso de grabación de audio del sistema?",
                    "did nobody speak, or is the system audio recording permission missing?"),
    }[track]


SRT_BLOCK = re.compile(
    r"(\d{2}:\d{2}:\d{2}),\d{3} --> [^\n]*\n(.*?)(?:\n\s*\n|\Z)", re.DOTALL
)
SPEAKER_PREFIX = re.compile(r"^\(speaker ([01?])\)\s*")


def wrap_tracks(folder: Path, tracks: tuple = ("yo", "otros")) -> List[str]:
    """Turns yo.pcm/otros.pcm into yo.wav/otros.wav; returns silence warnings."""
    warnings = []
    for track in tracks:
        pcm, wav = folder / f"{track}.pcm", folder / f"{track}.wav"
        if pcm.exists():
            if peak(pcm) == 0:
                warnings.append(tr(f"Aviso: {track}.wav está en silencio ({silence_hint(track)}).",
                                   f"Warning: {track}.wav is silent ({silence_hint(track)})."))
            with wave.open(str(wav), "wb") as out, open(pcm, "rb") as raw:
                out.setnchannels(1)
                out.setsampwidth(2)
                out.setframerate(SAMPLE_RATE)
                while True:
                    chunk = raw.read(1 << 20)
                    if not chunk:
                        break
                    out.writeframes(chunk)
            pcm.unlink()
        if not wav.exists():
            raise ActaError(tr(f"Falta la pista {wav}.", f"Track {wav} is missing."), EXIT_TRANSCRIPT)
    return warnings


def _run(command: List[str], log_path: Path, what: str) -> None:
    result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    log_path.write_text(result.stdout + result.stderr, encoding="utf-8")
    if result.returncode != 0:
        detail = result.stderr.strip()[-600:]
        raise ActaError(tr(f"{what} ha fallado.", f"{what} failed.") + f"\n{detail}\n{retry_hint()}", EXIT_TRANSCRIPT)


def merge_stereo(cfg: Config, folder: Path) -> Path:
    """One stereo WAV: left = yo, right = otros."""
    stereo = folder / "reunion.wav"
    _run(
        [
            cfg.tool("ffmpeg"), "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-i", str(folder / "yo.wav"), "-i", str(folder / "otros.wav"),
            "-filter_complex",
            "[0:a]aresample=16000,pan=mono|c0=c0[l];[1:a]aresample=16000,pan=mono|c0=c0[r];"
            "[l][r]join=inputs=2:channel_layout=stereo[a]",
            "-map", "[a]", "-c:a", "pcm_s16le", str(stereo),
        ],
        folder / "ffmpeg.log",
        tr("La unión de las pistas (ffmpeg)", "Merging the tracks (ffmpeg)"),
    )
    return stereo


def srt_to_text(srt: str) -> str:
    """`[hh:mm:ss] Yo|Otros: texto` per segment, so the minutes can cite timestamps."""
    lines = []
    for start, body in SRT_BLOCK.findall(srt):
        text = " ".join(body.split())
        speaker = "?"
        match = SPEAKER_PREFIX.match(text)
        if match:
            speaker = match.group(1)
            text = text[match.end():]
        if text:
            lines.append(f"[{start}] {SPEAKERS[speaker]}: {text}\n")
    return "".join(lines)


def transcribe(cfg: Config, folder: Path) -> List[str]:
    """Produces transcripcion.srt and transcripcion.txt; returns warnings."""
    for model in (cfg.model, cfg.vad_model):
        if not model.exists():
            raise ActaError(
                tr(f"No encuentro el modelo {model}. Descárgalo (ver README) o ajusta ACTA_MODEL.",
                   f"Cannot find the model {model}. Download it (see the README) or set ACTA_MODEL.")
                + "\n" + retry_hint(),
                EXIT_TRANSCRIPT,
            )
    if session.single_track(folder):
        # «Solo micrófono»: one track, no Yo/Otros split; every line is labelled "?".
        warnings = wrap_tracks(folder, ("yo",))
        audio, diarize = folder / "yo.wav", []
    else:
        warnings = wrap_tracks(folder)
        audio, diarize = merge_stereo(cfg, folder), ["-di"]
    command = [
        cfg.tool("whisper-cli"), "-m", str(cfg.model), "-f", str(audio), "-l", session.languages(folder)[0],
        # -vmsd 15 caps VAD speech chunks at 15 s: segments stay short (max ~6 s instead of ~18 s),
        # so -di decides Yo/Otros per short segment and turns are not merged under one label.
        "--vad", "-vm", str(cfg.vad_model), "-vmsd", "15", *diarize,
    ]
    glossary = cfg.glossary_terms()
    if glossary:
        command += ["--prompt", glossary]
    command += ["-np", "-osrt", "-of", str(folder / "transcripcion")]
    _run(command, folder / "whisper.log", tr("La transcripción (whisper-cli)", "The transcription (whisper-cli)"))
    srt = (folder / "transcripcion.srt").read_text(encoding="utf-8", errors="replace")
    (folder / "transcripcion.txt").write_text(srt_to_text(srt), encoding="utf-8")
    return warnings
