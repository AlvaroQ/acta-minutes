"""reunion.m4a: a treated mono mix of yo + otros, kept forever; the WAVs go once it and the acta exist."""
from __future__ import annotations

from pathlib import Path
from typing import List

from . import session
from .config import ActaError, Config
from .i18n import tr
from .transcript import _run

ARCHIVE_FILE = "reunion.m4a"
# yo: rumble cut, broadband hiss of the headset reduced, levelled up to the Teams track;
# otros: rumble cut only. Mixed without normalisation, limited, mono (audible in one earbud).
# No filter shifts time: the result stays sample-aligned with yo.wav/otros.wav (measured −5 ms ≈ 0).
FILTER = (
    "[0:a]highpass=f=80,afftdn=nr=12:nf=-65,volume=10dB[y];[1:a]highpass=f=80[o];"
    "[y][o]amix=inputs=2:normalize=0,alimiter=limit=0.9"
)
# «Solo micrófono»: the same clean-up of yo, without the +10 dB meant to match the Teams track.
SINGLE_FILTER = "[0:a]highpass=f=80,afftdn=nr=12:nf=-65,alimiter=limit=0.9"


def build(cfg: Config, folder: Path) -> Path:
    """Writes reunion.m4a from yo.wav/otros.wav through a temporary file, so it is never half written."""
    target = folder / ARCHIVE_FILE
    partial = folder / "reunion.tmp.m4a"
    if session.single_track(folder):
        inputs, chain = ["-i", str(folder / "yo.wav")], SINGLE_FILTER
    else:
        inputs, chain = ["-i", str(folder / "yo.wav"), "-i", str(folder / "otros.wav")], FILTER
    try:
        _run(
            [
                cfg.tool("ffmpeg"), "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                *inputs,
                "-filter_complex", chain,
                "-ac", "1", "-c:a", "aac", "-b:a", "48k", str(partial),
            ],
            folder / "m4a.log",
            tr("La creación de reunion.m4a (ffmpeg)", "Building reunion.m4a (ffmpeg)"),
        )
        partial.replace(target)
    finally:
        partial.unlink(missing_ok=True)
    return target


def can_build(folder: Path) -> bool:
    if not (folder / "yo.wav").exists():
        return False
    return session.single_track(folder) or (folder / "otros.wav").exists()


def _present(path: Path) -> bool:
    """A real, non-empty file: an empty or broken result never justifies deleting audio."""
    return path.is_file() and path.stat().st_size > 0


def finished(folder: Path, meta: dict) -> bool:
    """The session has its result: the acta, or the transcript when it is solo local."""
    required = "transcripcion.txt" if meta.get("solo_local") else "acta.md"
    return _present(folder / required)


def cleanup(folder: Path, meta: dict) -> List[str]:
    """Deletes the WAV/PCM files once the result and reunion.m4a exist; reunion.m4a stays forever.
    Without either, every audio file is kept: it is still the only source."""
    if not finished(folder, meta) or not _present(folder / ARCHIVE_FILE):
        return []
    deleted = [name for name in session.AUDIO_FILES if (folder / name).exists()]
    for name in deleted:
        (folder / name).unlink()
    return deleted
