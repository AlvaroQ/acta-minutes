# acta-minutes

**Take the minutes of your meetings without writing them: walk out with the minutes already drafted.**

![The acta menu bar menu and the Minutes window showing the minutes of an example meeting, with summary, decisions, an action table and timestamps](docs/images/minutes-viewer.png)

*Example meeting with fictional data.*

`acta` is a meeting-minutes tool for macOS. It records the meetings you join on your Mac (Teams, Google Meet in the browser, Zoom or any
other app, or just your microphone), transcribes them **locally** with Whisper and has Claude
draft clean, structured minutes: the topics discussed ranked by importance, context and reasons,
decisions (agreed or proposed), an action table with owners and dates, figures and estimates, what
worked, working agreements and open topics. Every point cites the second it was said: jump to that line of the transcript and
play it back.

No bot joins the call. No audio leaves your Mac. No subscription to yet another meeting service.

## Why it is different

- **Local first.** Recording, transcription and audio stay on your machine; only the transcript
  text goes to Claude, and with `--solo-local` not even that.
- **Nobody else in the call.** It captures the meeting app's audio through a Core Audio process
  tap, so there is no visible notetaker bot asking to be admitted.
- **Minutes you can trust.** Every `[hh:mm:ss]` in the acta links to that line of the transcript
  and to the audio, so any claim can be checked in seconds before you share it.
- **Built for sharing.** *Copiar para compartir* copies the minutes without the transcript, the
  timestamps or the notes meant only for you, ready to paste into an email.
- **A history you can browse.** A menu bar app keeps every meeting by month, with one search
  across subjects, minutes and transcripts, and a compact audio file kept for each one.
- **Spanish or English.** Choose the spoken language (or let Whisper detect it), the language of
  the minutes (a meeting in English can produce minutes in Spanish) and the language of the app.
- **Your vocabulary.** A glossary of names and technical terms helps both Whisper and Claude
  spell them right.

## How it works

1. **Start** a meeting from the menu bar (or `acta start "subject"`). You hear a short tone.
2. **Talk.** Your microphone and the meeting audio are recorded as two aligned tracks, so the
   transcript knows what *you* said and what the others said.
3. **Hang up and stop.** Whisper transcribes on your Mac, Claude drafts `acta.md`, and it
   opens: read it in the Actas window, fix, listen, copy and send.

## Requirements

- macOS 14.2 or later (Core Audio process taps), with Python 3.9+, Swift (Xcode Command Line
  Tools), `ffmpeg` and `whisper-cli` (whisper.cpp).
- [Claude Code](https://claude.com/claude-code) installed and signed in: the minutes are written
  by the `claude` CLI, running without tools, MCP servers or your personal settings.
- Microphone and system-audio permissions (see [Install](#install)).

**Please read [Consent](#consent) before recording anyone.**

## Install

Clone this repository, then run the installer from its folder:

```bash
cd acta-minutes
scripts/install.sh
```

The installer checks macOS and the Xcode Command Line Tools, offers to install what is missing
with Homebrew (`whisper-cpp`, `ffmpeg`, `python`), builds the two recorders, downloads the
Whisper models to `~/whisper-models` (or `ACTA_MODELS_DIR`; it asks before the 1.5 GB one), links `acta` into
`~/.local/bin` and, if you want, builds the menu bar app with a local certificate. It is safe to
run again, never uses `sudo` and never touches your actas or settings. `--yes` answers yes to
everything, `--no-app` skips the app, `--help` lists the options. Claude Code is not installed
for you: get it from [claude.com/claude-code](https://claude.com/claude-code) and sign in.

### Manual install

The same steps by hand:

1. Requirements: macOS 14.2+, Python 3.9+, Swift (`xcode-select --install`), and:
   ```bash
   brew install whisper-cpp ffmpeg     # whisper-cli and ffmpeg
   ```
   and clone this repository.
   plus [Claude Code](https://claude.com/claude-code) installed and signed in (`claude`).
2. Build the two recorders into `vendor/bin` (nothing is installed outside this folder):
   ```bash
   scripts/install-tools.sh
   ```
3. Download the models to `~/whisper-models`: `scripts/f1-prueba.sh` fetches the missing ones,
   or use the three `curl` URLs inside it.
4. Put `acta` on your `PATH`:
   ```bash
   ln -s "$PWD/bin/acta" ~/.local/bin/acta
   ```
5. Grant permissions to **the app that runs `acta`** (terminal, Raycast…) in System Settings →
   Privacy & Security: *Microphone*, and *Screen & System Audio Recording → System Audio
   Recording Only*. A missing permission does not fail: it records silence.
6. Optional, the menu bar app (recommended: no terminal during meetings):
   ```bash
   scripts/create-signing-cert.sh   # local self-signed certificate, once
   scripts/build-menubar.sh         # builds and signs vendor/ActaBar.app
   open vendor/ActaBar.app
   ```
   Then grant it *Microphone* and *System Audio Recording* the first time it asks (see
   [Menu bar app](#menu-bar-app)).

Your minutes are stored in `~/Actas` (or `ACTA_DIR`), outside this repository, and never leave
your Mac except for the transcript text sent to Claude.

## Use it

```bash
acta probar                         # optional, before the meeting: speak for 8 s
acta start "Revisión con cliente"   # before the meeting
acta stop                           # after hanging up: transcript + acta.md; the WAVs go, reunion.m4a stays
```

Output goes to `~/Actas/AAAA-MM-DD-asunto/`:

| File | Content |
|------|---------|
| `acta.md` | Header (subject, date, times, duration) written by acta, the draft by Claude, then an appendix with `transcripcion.txt` copied verbatim by acta so every `[hh:mm:ss]` can be checked; review before sharing, and remove the appendix if the readers should not get the literal transcript. Claude puts any note for you in a final `## Notas para el revisor` block, never in the body |
| `transcripcion.txt` | `[hh:mm:ss] Yo: …` / `[hh:mm:ss] Otros: …`, one line per segment |
| `transcripcion.srt` | Raw whisper-cli output |
| `yo.wav`, `otros.wav`, `reunion.wav` | Microphone, Teams audio, stereo mix; deleted automatically once `acta.md` (or the transcript, solo local) and `reunion.m4a` exist |
| `reunion.m4a` | Mono mix of both tracks for listening (AAC 48 kbps, ~23 MB per hour; your microphone denoised and levelled), time-aligned with the transcript; made right after transcribing and kept forever, so every acta in the history can be listened to |
| `yo.log`, `otros.log`, `whisper.log`, `ffmpeg.log`, `m4a.log` | Output of each tool, for troubleshooting |
| `avisos.log` | Written only if a track was silent or a recorder stopped 30 s into the meeting |

## Consent

Recording people is your responsibility. A local capture does not trigger the recording banner
of Teams or Meet, so **tell everyone at the start that you are recording** and why. Voices are
personal data (GDPR in the EU), and rules differ by country and by company.
If somebody objects: `acta stop --descartar` and take notes by hand. This is not legal advice;
check your company policy and client NDAs before sending transcripts to Claude.

## Commands

| Command | What it does |
|---------|--------------|
| `acta probar [--fuente F]` | Records 8 s from both sources and checks levels, models and `claude`; records nothing to `~/Actas` |
| `acta start "asunto" [--solo-local] [--fuente F] [--hablado es\|en\|auto] [--idioma-acta es\|en]` | Starts the recorders in the background; `F` is the capture source (see below); `--hablado` is the spoken language (whisper `-l`; `es` default, `en`, or `auto` to detect it) and `--idioma-acta` the language of the acta (`es` default; `en` uses `prompt-acta.en.md` and English headings such as `## Appendix: automatic transcript` and `## Notes for the reviewer`); both are saved in `sesion.json` so `acta procesar` keeps them |
| `acta fuentes [--json]` | Lists the capture sources and the default one |
| `acta stop [--solo-local]` | Stops, transcribes, drafts the minutes, opens `acta.md` |
| `acta stop --descartar` | Stops and deletes the whole session folder |
| `acta status [--json]` | Shows whether it is recording and the level of each track |
| `acta pendientes [--json]` | Lists the half-processed sessions (no transcript, or no acta), newest first |
| `acta sesiones [--json]` | Lists every session (the history), newest first |
| `acta procesar [carpeta]` | Runs the steps still missing (after a whisper or Claude failure) |
| `acta borrar carpeta` | Moves a session folder to the macOS Trash (recoverable there); refuses the live recording and anything that is not a session folder directly inside `ACTA_DIR` |
| `acta renombrar carpeta "nombre"` | Changes the name (subject) a session is listed with; the folder and acta.md stay as they are. Refuses the live recording, an empty name and anything that is not a session folder directly inside `ACTA_DIR` |
| `acta ajustes [--json] [--poner clave=valor] [--editar-prompt] [--restablecer-prompt]` | Shows the effective settings and their origin, saves one key in `~/.config/acta/settings.json`, or edits and resets the minutes prompt |

`--solo-local` is for sensitive meetings: the session is transcribed but nothing is sent to
Claude, now or in a later `acta procesar`.

There is no validation step: the actas form a history to browse. The original WAV/PCM files are
deleted automatically once the result exists (`acta.md`, or `transcripcion.txt` in solo-local
sessions) and `reunion.m4a` exists; without either, every audio file is kept and `acta procesar`
finishes the job later (it also cleans older finished sessions). `reunion.m4a` is never deleted.

`--json` prints one JSON document for the menu bar app: `status` gives `grabando`, `asunto`,
`inicio`, `carpeta`, `solo_local` and `pistas.{yo,otros}.{activo,nivel}`; `pendientes` gives a list
of `carpeta`, `asunto`, `inicio`, `fin`, `solo_local`, `grabando`, `transcripcion`, `acta`; `sesiones`
gives the same fields for every session plus `validada`, `audio` (some audio file is still there) and,
when set, `validada_el`, `audio_hasta` and `audio_borrado_el`.

Exit codes: `0` ok · `1` invalid state · `2` usage · `3` capture · `4` transcription · `5` minutes.
`acta probar` uses the same codes: `3` silent microphone, `4` missing model, `5` no `claude`. A
silent Teams track is only a note, since nobody may be talking yet.

## Menu bar app

`ActaBar.app` puts the same commands in the menu bar, so no terminal is needed during a
meeting. It is a thin layer: every click runs this repository's `bin/acta`.

| Menu | Runs |
|------|------|
| Probar micrófono y audio… | `acta probar`, result in a dialog |
| Empezar reunión con Teams… | asks for the subject and *Solo local*, then `acta start --fuente teams`, whatever the default source is (the default is not changed) |
| Grabar con → Teams · Navegador (Meet…) · Solo micrófono · Todo el sistema · Otra app… | `acta fuentes --json` for the list; the choice is saved as the default (`acta ajustes --poner source=…`), then the recording starts. *Otra app…* opens a picker in /Applications |
| While recording: subject, start time, level of *yo* and *otros* (no *otros* line for *Solo micrófono*) | `acta status --json` every 2 s |
| Terminar y redactar el acta / Terminar solo en local / Descartar la grabación… | `acta stop`, `--solo-local`, `--descartar` (asks first) |
| Abrir actas… (⌘O) | opens the *Actas* window, below |
| Ajustes… (⌘,) | the settings window: default source and microphone, Claude model, minutes instructions (the *Cambiar* menu: *Editar…* edits a copy of the bundled prompt, *Elegir otro fichero…* picks your own, *Restablecer las de fábrica…* goes back to the factory prompt), glossary, tone. Reads `acta ajustes --json`, saves with `acta ajustes --poner`; a setting fixed by an environment variable is shown greyed out with its variable; the version sits in the bottom corner |
| Por terminar (only when a session is half-processed) → Reintentar, Abrir carpeta · Recientes → the last 5 actas, opened in the Actas window | `acta sesiones --json` every 2 s, `acta procesar` |

![The acta Settings window: default source, microphone, start and end tone, Claude model, spoken language, language of the minutes, glossary and interface language](docs/images/settings.png)

### Actas window

*Abrir actas…* opens one window (the app shows a Dock icon only while it is open). Left: every
session from `acta sesiones --json`, grouped by month as a history, with one search field (⌘F) that
filters by subject and by the text of each acta and transcript (local, no index; the appendix is
not counted twice) and shows the match count. The same search marks every match in the open acta
and transcript, with a bar to step through them (⌘G / ⇧⌘G); clearing it removes the marks. The list refreshes by itself when something changes in `ACTA_DIR`; the live
recording shows its levels and is read-only. Right: the selected session with tabs *Acta*,
*Transcripción* (one row per line, *Yo* / *Otros* tinted, read-only; click a time to play from it)
and *Archivos* (files with kind and size; space for Quick Look, double click to
open). In *Acta* every `[hh:mm:ss]` is a link: it jumps to that line of the transcript, and ▶ in the
player bar plays from that second (`reunion.m4a`, else `reunion.wav` mixed to mono, so one earbud
hears everybody; ⌥Space). *Copiar para compartir* (button above the acta, ⇧⌘C) puts the acta on the
pasteboard without the appendix, without `## Notas para el revisor`, without any paragraph that
starts with an emphasised *Nota:* (`_Nota:_`, `*Nota:*`, `**Nota:**`; still shown in the app) and without the `[hh:mm:ss]`
(a table column left empty, like *Ref.*, goes too), as text and as HTML so
tables survive a paste into Mail or Outlook; `acta.md` is not changed. The page runs no scripts
and loads nothing from the network; web links open in the browser. *Ver / Editar* (⌘E) switches the Acta tab to the raw
Markdown, appendix included, with undo (⌘Z). It saves by itself a second after you stop typing,
when you change session and when you leave Editar or close the window; it writes only when the
text really changed, through a temporary file and a rename. If `acta.md` changes outside the app
while you edit, it asks *Conservar la mía* or *Usar la del disco* and writes nothing until you
choose. If an edit cannot be saved (that conflict, or a write error) the app stays in Editar; closing
the window or quitting then copies your text to the pasteboard and says so. Only `acta.md` is editable. The context menu and the toolbar offer *Mostrar en Finder*, *Reintentar* and
*Mover a la Papelera…* (`acta borrar`), each confirming first and naming the folder. *Renombrar…*
in the context menu (or a double click on a session) changes the name it is listed with
(`acta renombrar`); the folder and acta.md do not change.

Install, once:

```bash
scripts/create-signing-cert.sh   # local self-signed certificate "acta local"; asks for your login password
scripts/build-menubar.sh         # builds and signs vendor/ActaBar.app (icon drawn by tools/make-icon.swift)
open vendor/ActaBar.app
```

- **Permissions.** The app launches the recorders, so macOS asks *it*, not your terminal, for
  *Microphone* and *System Audio Recording*. Grant both on the first `Probar` (or in System
  Settings → Privacy & Security). A missing permission records silence, which `Probar` reports.
- **Why the certificate.** macOS ties those permissions to the app's signature. With the stable
  local certificate they survive rebuilds; with `ACTA_SIGN_IDENTITY=-` (ad hoc) every rebuild
  needs them granted again.
- **PATH.** Apps opened from Finder do not get your shell `PATH`; the app runs `acta` with
  `/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`.
- **Repository path.** It is written into the app when it is built: rebuild after moving the repo.
- **Start at login:** System Settings → General → Login Items → add `vendor/ActaBar.app`.
- Quitting the app does not stop a recording; the CLI and the app share the same state. *Salir*
  is disabled while a command (for example the transcription after *Terminar*) is running.

## Under the hood

| Step | Tool | Detail |
|------|------|--------|
| Teams audio → `otros` | [audiotee](https://github.com/makeusabrew/audiotee) (Core Audio process tap) | Taps only the Teams helper processes; no driver, no change to the sound output |
| Microphone → `yo` | `acta-mic` (`tools/acta-mic.swift`, AVAudioEngine) | System default input (`ACTA_MIC` to override); pads silence if the device stalls so both tracks stay aligned |
| Stereo mix | `ffmpeg` | Left = yo, right = otros |
| Transcript | `whisper-cli -l <spoken language> --vad -vmsd 15 -di` | full `large-v3-turbo`; `-di` labels each segment by the louder channel; `-vmsd 15` keeps segments short so turns get their own label |
| Minutes | `claude -p --model opus` | stdin = `transcripcion.txt` fenced as data + glossary + `prompt-acta.md` (or `prompt-acta.en.md`); run without tools, MCP, hooks or session history, stopped after `ACTA_CLAUDE_TIMEOUT`; cited timestamps up to 2 s off a transcript line are moved onto it, and the rest are listed in the reviewer notes |

If no Teams process can be tapped, `acta start` warns and records all system audio instead
(browser, notifications and music included). Start Teams before `acta start`.

### Start and stop tone

`acta start` plays a short sound (Glass) once the recording really runs, and `acta stop` another
(Bottle) as soon as the recorders stop, before transcribing. It plays on this Mac's output only:
the Teams, browser and app taps never include acta, so the call does not get it. With open
speakers the microphone can pick it up, and with source `sistema` it lands in the *otros* track;
with headphones only you hear it. Turn it off with `ACTA_TONO=0` or the `tone` setting.

### Capture sources

`--fuente` (or `ACTA_FUENTE`, or the `source` setting) chooses what the second track records:

| Source | Records as *otros* |
|--------|--------------------|
| `teams` (default) | the audio of the Microsoft Teams processes |
| `navegador` | every installed browser (Chrome, Brave, Edge, Arc, Firefox, Safari…): use it for Google Meet and other web calls. It records **all** browser audio, a video in another tab included. Safari plays through the shared WebKit process, so other WebKit apps may be heard too |
| `app:/Applications/Zoom.app` | the processes inside that app bundle (Zoom, Slack, FaceTime…) |
| `microfono` | nothing: only your microphone is recorded (in-person meetings, voice notes). The transcript has one track, so lines carry no speaker (`?`) |
| `sistema` | all system audio |

When the chosen app plays no audio yet, `acta start` warns and records all system audio. The
source is stored in `sesion.json` (`fuente`) and listed by `acta sesiones --json`. `ACTA_TAP`
(`teams`/`sistema`) keeps working; `ACTA_FUENTE` wins over it.

Why not `ffmpeg -f avfoundation` for the microphone: on macOS 27 it drops about 10% of the
audio frames, which shortens `yo` against `otros` (about 6 minutes per hour) and breaks the
Yo/Otros labels. Timestamps after a long silence are approximate (whisper's VAD).

Model choice (10 min of public Spanish conversation on an M4 Pro): the full and the q5_0
model both take about 25 s per 10 min (2.5 min per hour of meeting) and agree on 98.6% of the
words; the full one is the default because it is not slower and fixed some phrases the q5_0
one garbled. Recheck with `scripts/f1-prueba.sh` on your own recordings.

## Configuration

| Variable | Default | Purpose |
|----------|---------|---------|
| `ACTA_DIR` | `~/Actas` | Where sessions are stored |
| `ACTA_MODELS_DIR` | `~/whisper-models` | Where the models live |
| `ACTA_MODEL` | `ggml-large-v3-turbo.bin` | Whisper model (the quantized one: `ggml-large-v3-turbo-q5_0.bin`) |
| `ACTA_GLOSARIO` | `~/Actas/glosario.txt` | Names and terms: passed to whisper `--prompt` and to Claude so the acta spells them right |
| `ACTA_MIC` | `default` | Part of the input device name, e.g. `Anker` |
| `ACTA_FUENTE` | `teams` | Capture source: `teams`, `navegador`, `microfono`, `sistema`, `app:<path .app>` |
| `ACTA_TAP` | `teams` | Older variable: `sistema` records all system audio; `ACTA_FUENTE` wins |
| `ACTA_PROBAR_S` | `8` | Seconds recorded by `acta probar` |
| `ACTA_ABRIR` | `1` | `0` does not open `acta.md` |
| `ACTA_NOTIFICAR` | `1` | `0` disables the 30 s level notification |
| `ACTA_CLAUDE_MODEL` | `opus` | Claude model used for the minutes |
| `ACTA_PROMPT` | `prompt-acta.md` / `prompt-acta.en.md` | Your own instructions for the minutes, used for every language instead of the bundled prompt; the transcript and glossary are still placed before them. Keep a `## Notas para el revisor` (or `## Notes for the reviewer`) block if you want the viewer to highlight it. The menu bar app reads the `prompt` setting instead (see below) |
| `ACTA_CLAUDE_TIMEOUT` | `900` | Seconds before a minutes call that never answers is stopped (the transcript is kept; retry with `acta procesar`) |
| `ACTA_IDIOMA_HABLADO` | `es` | spoken language for whisper: `es`, `en` or `auto` (`--hablado` wins) |
| `ACTA_IDIOMA_ACTA` | `es` | language of the acta: `es` or `en` (`--idioma-acta` wins) |
| `ACTA_INTERFAZ` | `sistema` | interface language of the CLI and the app: `sistema` (the system language: English when `LC_ALL`, else `LC_MESSAGES`, else `LANG` starts with `en`, otherwise Spanish), `es` or `en` |
| `ACTA_TONO` | `1` | `0` turns off the tone played when a recording starts and stops |

### Claude isolation

Every Claude call runs with `--setting-sources ""`, so your `~/.claude/CLAUDE.md` and output
style never reach it.

### Settings file

The menu bar app does not see your shell environment, so the settings it needs also live in
`~/.config/acta/settings.json`, shared by the CLI and the app (an older `ajustes.json` is renamed to it the first time it is read, and its Spanish keys such as `microfono` are still read and replaced by the English ones when a setting is saved). Precedence: environment variable >
file > default, so nothing changes for you until the file exists.

| Key | Variable | Values |
|-----|----------|--------|
| `source` | `ACTA_FUENTE` (or `ACTA_TAP`) | `teams`, `navegador`, `microfono`, `sistema`, `app:<path .app>` |
| `microphone` | `ACTA_MIC` | part of the input device name, `default` |
| `claude_model` | `ACTA_CLAUDE_MODEL` | e.g. `opus`, `sonnet` |
| `tone` | `ACTA_TONO` | sí/no |
| `spoken_language` | `ACTA_IDIOMA_HABLADO` | `es` / `en` / `auto` |
| `minutes_language` | `ACTA_IDIOMA_ACTA` | `es` / `en` |
| `interface_language` | `ACTA_INTERFAZ` | `sistema` / `es` / `en` |
| `prompt` | `ACTA_PROMPT` | path of your own prompt file; `prompt=` goes back to the bundled one |

`acta ajustes --editar-prompt` prints the prompt file to edit: the one in use, or the first time
a copy of the bundled prompt for the language of the minutes, saved as
`~/.config/acta/prompt-acta.md` (or `prompt-acta.en.md`) and selected. The repository file is
never edited, so updates keep working. `acta ajustes --restablecer-prompt` goes back to the
factory prompt and deletes that copy; a file you chose yourself is never deleted.

```bash
acta ajustes                        # effective values and where each one comes from
acta ajustes --json                 # same, for the app
acta ajustes --poner microphone=Anker  # validates and saves one key, keeps the others
```

A broken file is reported by `acta ajustes` (exit 1) and as a warning by the other commands,
which carry on with the defaults: it never blocks `acta stop` during a recording.

Glossary tip: write it as a sentence ("Reunión técnica sobre Kubernetes, Terraform y la API de pagos."). A label
such as "Términos:" can leak into the transcript.

## Troubleshooting

| Symptom | Likely cause |
|---------|--------------|
| "yo.wav está en silencio" | Headset mic muted, wrong default input, or missing Microphone permission |
| "otros.wav está en silencio" | Nobody spoke (guest not admitted, muted phone), or missing System Audio Recording permission |
| Exit `4` | Model missing or whisper-cli failed; the audio is kept, run `acta procesar` |
| Exit `5` | Claude failed (network, login); the transcript is kept, run `acta procesar` |
| "Ya hay una grabación en curso" after a reboot | Run `acta stop` to process what was recorded, or `acta stop --descartar` |

## Development

```bash
python3 -m unittest discover -s tests     # stdlib only; external tools are faked on PATH
swift test --package-path tools/ActaBar   # menu bar app logic (JSON, commands, runner)
scripts/f1-prueba.sh reunion.mp4 "glosario"   # compare both models on a real recording
```

The minutes are written through a small port, `MinutesWriter` in `acta/writer.py`:
`write_minutes` builds the input and post-processes the answer, and the adapter only turns that
input into Markdown. `ClaudeCliWriter` (the isolated `claude -p` call) is the only adapter; another
provider is another class with the same `write(message, text, cwd)` method.

Out of scope for now: telling the external participants apart (pyannote), live transcription.

## License

MIT, see [LICENSE](LICENSE). The recorders build on [audiotee](https://github.com/makeusabrew/audiotee) (MIT).
