"""Two detached recorders: acta-mic for the microphone, audiotee for the Teams tap.

Both write raw 16 kHz mono s16le PCM so an interrupted recording stays readable
and the level check can read the tail of a file that is still growing.
"""
from __future__ import annotations

import array
import ctypes
import os
import signal
import subprocess
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

from .config import EXIT_CAPTURE, ActaError, Config
from .i18n import tr

SAMPLE_RATE = 16000
BYTES_PER_SECOND = SAMPLE_RATE * 2


def system_tap_warning() -> str:
    return tr("Aviso: no se pudo limitar la captura a Teams; se graba todo el audio del sistema.",
              "Warning: the capture could not be limited to Teams; all system audio is recorded.")


Recorder = Dict[str, Any]  # {"pid": int, "marca": str}


def _spawn(command: List[str], stdout_path: Path, log_path: Path) -> subprocess.Popen:
    """Detached from this process group so it keeps recording after `acta start` exits."""
    with open(log_path, "ab") as log, open(stdout_path, "wb") as out:
        return subprocess.Popen(
            command, stdin=subprocess.DEVNULL, stdout=out, stderr=log, start_new_session=True
        )


def _log_tail(path: Path) -> str:
    return path.read_text(errors="replace").strip()[-600:] if path.exists() else ""


def _is_core_audio_client(pid: int) -> bool:
    """True when Core Audio knows `pid` as a process object (required to tap it)."""

    class PropertyAddress(ctypes.Structure):
        _fields_ = [("selector", ctypes.c_uint32), ("scope", ctypes.c_uint32), ("element", ctypes.c_uint32)]

    def fourcc(code: str) -> int:
        return int.from_bytes(code.encode("ascii"), "big")

    core_audio = ctypes.CDLL("/System/Library/Frameworks/CoreAudio.framework/CoreAudio")
    # kAudioHardwarePropertyTranslatePIDToProcessObject on kAudioObjectSystemObject (1).
    address = PropertyAddress(fourcc("id2p"), fourcc("glob"), 0)
    pid_value = ctypes.c_int32(pid)
    process_object = ctypes.c_uint32(0)
    size = ctypes.c_uint32(ctypes.sizeof(process_object))
    status = core_audio.AudioObjectGetPropertyData(
        ctypes.c_uint32(1),
        ctypes.byref(address),
        ctypes.c_uint32(ctypes.sizeof(pid_value)),
        ctypes.byref(pid_value),
        ctypes.byref(size),
        ctypes.byref(process_object),
    )
    return status == 0 and process_object.value != 0


def teams_audio_pids(cfg: Config) -> List[int]:
    """PIDs of the Teams helper processes registered with Core Audio."""
    if cfg.teams_pids is not None:
        return cfg.teams_pids
    try:
        listing = subprocess.run(
            ["ps", "-axo", "pid=,comm="], capture_output=True, text=True, check=True
        ).stdout
        candidates = [
            int(line.split(None, 1)[0])
            for line in listing.splitlines()
            if "Microsoft Teams" in line
        ]
        return [pid for pid in candidates if _is_core_audio_client(pid)]
    except (OSError, subprocess.SubprocessError, ValueError):
        return []


# Browsers whose audio comes from helper processes inside their own .app (Google Meet and
# other web calls). Safari plays through the shared WebKit GPU process instead (unverified).
BROWSERS = (
    "Google Chrome", "Brave Browser", "Microsoft Edge", "Arc", "Firefox", "Opera", "Vivaldi",
    "Chromium", "Safari",
)
WEBKIT_AUDIO_PROCESS = "com.apple.WebKit.GPU"
APP_DIRS = (Path("/Applications"), Path.home() / "Applications")


def installed_browsers() -> List[Path]:
    return [
        folder / f"{name}.app"
        for name in BROWSERS
        for folder in APP_DIRS
        if (folder / f"{name}.app").is_dir()
    ]


def bundle_pids(
    listing: str, bundles: List[str], is_client: Callable[[int], bool], extra: Tuple[str, ...] = ()
) -> List[int]:
    """PIDs from `ps -axo pid=,comm=` whose executable lives inside one of `bundles`."""
    prefixes = tuple(bundle.rstrip("/") + "/" for bundle in bundles)
    pids = []
    for line in listing.splitlines():
        parts = line.split(None, 1)
        if len(parts) != 2 or not parts[0].isdigit():
            continue
        command = parts[1].strip()
        if command.startswith(prefixes) or any(name in command for name in extra):
            pid = int(parts[0])
            if is_client(pid):
                pids.append(pid)
    return pids


def source_name(source: str, translate: bool = True) -> str:
    """Human name of a capture source for messages and the menu. `translate=False` keeps the
    Spanish name (the `nombre` of `acta fuentes --json`, which the app reads)."""
    if source.startswith("app:"):
        return Path(source[4:]).stem
    pick = tr if translate else (lambda es, en: es)
    names = {
        "teams": "Teams",
        "navegador": pick("Navegador (Meet…)", "Browser (Meet…)"),
        "microfono": pick("Solo micrófono", "Microphone only"),
        "sistema": pick("Todo el sistema", "Whole system"),
    }
    return names.get(source, source)


def tap_name(source: Optional[str]) -> str:
    """Short name of what the second track records, for messages: Teams, navegador or the app.
    teams and sistema (the long-standing Teams fallback) keep saying Teams."""
    if source and source.startswith("app:"):
        return Path(source[4:]).stem
    return tr("navegador", "browser") if source == "navegador" else "Teams"


def of_tap(source: Optional[str]) -> str:
    """«de Teams», «del navegador», «de Zoom» (English: from Teams, from the browser)."""
    name = tap_name(source)
    if name == tr("navegador", "browser"):
        return tr("del navegador", "from the browser")
    return tr(f"de {name}", f"from {name}")


def source_audio_pids(cfg: Config) -> List[int]:
    """PIDs to tap for a navegador or app:<path> source."""
    if cfg.source_pids is not None:
        return cfg.source_pids
    if cfg.tap_mode == "navegador":
        bundles, extra = [str(path) for path in installed_browsers()], (WEBKIT_AUDIO_PROCESS,)
    else:
        bundles, extra = [cfg.tap_mode[4:]], ()
    try:
        listing = subprocess.run(
            ["ps", "-axo", "pid=,comm="], capture_output=True, text=True, check=True
        ).stdout
        return bundle_pids(listing, bundles, _is_core_audio_client, extra)
    except (OSError, subprocess.SubprocessError, ValueError):
        return []


def _tap_pids(cfg: Config) -> Tuple[List[int], List[str]]:
    """Processes to tap (empty = whole system) and the warnings about it."""
    if cfg.tap_mode == "teams":
        pids = teams_audio_pids(cfg)
        return pids, ([] if pids else [system_tap_warning()])
    if cfg.tap_mode == "navegador" or cfg.tap_mode.startswith("app:"):
        pids = source_audio_pids(cfg)
        name = source_name(cfg.tap_mode)
        warning = tr(f"Aviso: no se encontró audio de {name}; se graba todo el audio del sistema.",
                     f"Warning: no audio from {name} was found; all system audio is recorded.")
        return pids, ([] if pids else [warning])
    return [], []


def _start_tap(audiotee: str, folder: Path, pids: List[int]) -> subprocess.Popen:
    command = [audiotee, "--sample-rate", str(SAMPLE_RATE)]
    if pids:
        command += ["--include-processes", *map(str, pids)]
    return _spawn(command, folder / "otros.pcm", folder / "otros.log")


def _end(process: subprocess.Popen, timeout: float = 5.0) -> None:
    """Terminates a recorder we spawned and waits for it, so none outlives a failed start."""
    if process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def start(cfg: Config, folder: Path) -> Tuple[Recorder, Optional[Recorder], List[str]]:
    """Starts the recorders; returns (mic, tap or None for microfono, warnings) or raises after cleaning up."""
    acta_mic = cfg.tool("acta-mic")
    with_tap = cfg.tap_mode != "microfono"
    audiotee = cfg.tool("audiotee") if with_tap else ""
    pids, warnings = _tap_pids(cfg) if with_tap else ([], [])

    mic_command = [acta_mic] if cfg.mic == "default" else [acta_mic, "--device", cfg.mic]
    mic = _spawn(mic_command, folder / "yo.pcm", folder / "yo.log")
    tap = _start_tap(audiotee, folder, pids) if with_tap else None
    time.sleep(cfg.startup_wait)

    if tap is not None and tap.poll() is not None and pids:
        # audiotee aborts when a PID stops being a Core Audio client; a system-wide tap still works.
        warnings.append(system_tap_warning())
        tap = _start_tap(audiotee, folder, [])
        time.sleep(cfg.startup_wait)

    failures = []
    if mic.poll() is not None:
        failures.append(tr("micrófono (acta-mic): ", "microphone (acta-mic): ") + _log_tail(folder / "yo.log"))
    if tap is not None and tap.poll() is not None:
        failures.append(f"audio {of_tap(cfg.tap_mode)} (audiotee): "
                        + _log_tail(folder / "otros.log"))
    if failures:
        for process in (mic, tap):
            if process is not None:
                _end(process)
        raise ActaError(tr("No se pudo iniciar la grabación.", "Could not start the recording.")
                        + "\n" + "\n".join(failures), EXIT_CAPTURE)

    # The full binary path is the marker `is_running` looks for in the process command line.
    tap_recorder = {"pid": tap.pid, "marca": audiotee} if tap is not None else None
    return {"pid": mic.pid, "marca": acta_mic}, tap_recorder, warnings


def is_running(recorder: Optional[Recorder]) -> bool:
    """Alive and still the process we started (guards against PID reuse)."""
    if recorder is None:
        return False
    result = subprocess.run(
        ["ps", "-p", str(recorder["pid"]), "-o", "command="], capture_output=True, text=True
    )
    return result.returncode == 0 and recorder["marca"] in result.stdout


def stop(recorder: Recorder, timeout: float = 10.0) -> None:
    if not is_running(recorder):
        return
    os.kill(recorder["pid"], signal.SIGTERM)
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not is_running(recorder):
            return
        time.sleep(0.05)
    os.kill(recorder["pid"], signal.SIGKILL)


def peak(path: Path, tail_seconds: Optional[float] = None) -> int:
    """Highest absolute sample of a raw PCM file (0 means digital silence)."""
    if not path.exists():
        return 0
    size = path.stat().st_size // 2 * 2
    start_at = 0
    if tail_seconds is not None:
        start_at = max(0, size - int(tail_seconds * BYTES_PER_SECOND) // 2 * 2)
    highest = 0
    with open(path, "rb") as handle:
        handle.seek(start_at)
        remaining = size - start_at
        while remaining > 0:
            chunk = handle.read(min(remaining, 1 << 20))
            if not chunk:
                break
            remaining -= len(chunk)
            samples = array.array("h")
            samples.frombytes(chunk[: len(chunk) // 2 * 2])
            if samples:
                highest = max(highest, abs(min(samples)), max(samples))
    return highest
