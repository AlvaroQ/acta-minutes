#!/usr/bin/env bash
# One-step installer for acta: Homebrew dependencies, the two recorders, the Whisper models,
# the `acta` command on your PATH and, optionally, the menu bar app.
# Safe to run again: whatever is already in place is skipped. Never uses sudo and never touches
# your actas (~/Actas) or your settings.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
models_dir="${ACTA_MODELS_DIR:-$HOME/whisper-models}"
link_dir="$HOME/.local/bin"
assume_yes=0
build_app=1

language="es"
for value in "${LC_ALL:-}" "${LC_MESSAGES:-}" "${LANG:-}"; do
  if [ -n "$value" ]; then
    case "$value" in en*) language="en" ;; esac
    break
  fi
done

say() { if [ "$language" = "en" ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi; }
step() { printf '\n==> '; say "$1" "$2"; }
fail() { say "$1" "$2" >&2; exit 1; }

# ask "pregunta" "question": Enter or y/s = yes; n or end of input = no; --yes answers yes.
ask() {
  if [ "$assume_yes" = 1 ]; then return 0; fi
  if [ "$language" = "en" ]; then printf '%s [Y/n] ' "$2"; else printf '%s [S/n] ' "$1"; fi
  local answer
  if ! read -r answer; then echo; return 1; fi
  case "$answer" in ""|[yYsS]*) return 0 ;; *) return 1 ;; esac
}

usage() {
  say "Uso: scripts/install.sh [--yes] [--no-app]

  --yes     responde que sí a todo (instalar dependencias, descargar modelos)
  --no-app  no crea el certificado local ni la app de la barra de menús
  --help    muestra esta ayuda" \
"Usage: scripts/install.sh [--yes] [--no-app]

  --yes     answer yes to everything (install dependencies, download models)
  --no-app  skip the local certificate and the menu bar app
  --help    show this help"
}

for argument in "$@"; do
  case "$argument" in
    --yes|-y) assume_yes=1 ;;
    --no-app) build_app=0 ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

step "Comprobando macOS" "Checking macOS"
version="$(sw_vers -productVersion)"
if ! awk -v v="$version" 'BEGIN { split(v, p, "."); exit !((p[1] > 14) || (p[1] == 14 && p[2] >= 2)) }'; then
  fail "acta necesita macOS 14.2 o posterior (tienes $version)." "acta needs macOS 14.2 or later (you have $version)."
fi
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null; then
  fail "Faltan las Xcode Command Line Tools: ejecuta xcode-select --install y vuelve a lanzar este script." \
       "The Xcode Command Line Tools are missing: run xcode-select --install and run this script again."
fi

if [ -e "$link_dir" ] && [ ! -d "$link_dir" ]; then
  fail "$link_dir existe pero no es una carpeta: muévelo o bórralo y vuelve a lanzar este script." \
       "$link_dir exists but is not a folder: move or delete it and run this script again."
fi

step "Comprobando dependencias" "Checking dependencies"
missing=()
command -v whisper-cli >/dev/null || missing+=("whisper-cpp")
command -v ffmpeg >/dev/null || missing+=("ffmpeg")
if ! command -v python3 >/dev/null || ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
  missing+=("python")
fi
if [ "${#missing[@]}" -gt 0 ]; then
  if ! command -v brew >/dev/null; then
    fail "Faltan ${missing[*]} y no está Homebrew. Instálalo desde https://brew.sh y vuelve a lanzar este script." \
         "${missing[*]} are missing and Homebrew is not installed. Install it from https://brew.sh and run this script again."
  fi
  if ! ask "¿Instalar con Homebrew: ${missing[*]}?" "Install with Homebrew: ${missing[*]}?"; then
    fail "Sin ${missing[*]} acta no puede funcionar: no se instala nada más." \
         "acta cannot work without ${missing[*]}: nothing else is installed."
  fi
  brew install "${missing[@]}"
else
  say "whisper-cli, ffmpeg y python3 ya están instalados." "whisper-cli, ffmpeg and python3 are already installed."
fi
claude_missing=0
if ! command -v claude >/dev/null; then
  claude_missing=1
  say "Aviso: falta Claude Code (el comando claude), que redacta las actas. Instálalo desde https://claude.com/claude-code e inicia sesión." \
      "Warning: Claude Code (the claude command), which writes the minutes, is missing. Install it from https://claude.com/claude-code and sign in."
fi

step "Compilando los grabadores" "Building the recorders"
"$root/scripts/install-tools.sh"

step "Modelos de Whisper en $models_dir" "Whisper models in $models_dir"
fetch() {
  local name="$1" url="$2"
  if [ -s "$models_dir/$name" ]; then
    say "$name ya está descargado." "$name is already downloaded."
    return 0
  fi
  mkdir -p "$models_dir"
  curl -L --fail -C - -o "$models_dir/$name.part" "$url/$name"
  mv "$models_dir/$name.part" "$models_dir/$name"
}
fetch ggml-silero-v5.1.2.bin https://huggingface.co/ggml-org/whisper-vad/resolve/main
if [ -s "$models_dir/ggml-large-v3-turbo.bin" ] || \
   ask "¿Descargar el modelo de transcripción ggml-large-v3-turbo.bin (1,5 GB)?" \
       "Download the transcription model ggml-large-v3-turbo.bin (1.5 GB)?"; then
  fetch ggml-large-v3-turbo.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main
else
  say "Sin descargar: ggml-large-v3-turbo.bin. Vuelve a lanzar este script cuando quieras descargarlo." \
      "Not downloaded: ggml-large-v3-turbo.bin. Run this script again when you want to download it."
fi

step "Comando acta" "The acta command"
mkdir -p "$link_dir"
target="$root/bin/acta"
if [ -L "$link_dir/acta" ] && [ "$(readlink "$link_dir/acta")" = "$target" ]; then
  say "$link_dir/acta ya apunta a este repositorio." "$link_dir/acta already points to this repository."
elif [ -L "$link_dir/acta" ] && [ ! -e "$link_dir/acta" ]; then
  say "Aviso: $link_dir/acta apunta a $(readlink "$link_dir/acta"), que no existe. Para usar este repositorio: ln -sf $target $link_dir/acta" \
      "Warning: $link_dir/acta points to $(readlink "$link_dir/acta"), which does not exist. To use this repository: ln -sf $target $link_dir/acta"
elif [ -e "$link_dir/acta" ] || [ -L "$link_dir/acta" ]; then
  say "Se deja como está: $link_dir/acta ya existe y apunta a $(readlink "$link_dir/acta" || echo "otro fichero")." \
      "Left as it is: $link_dir/acta already exists and points to $(readlink "$link_dir/acta" || echo "another file")."
else
  ln -s "$target" "$link_dir/acta"
  say "Creado $link_dir/acta." "Created $link_dir/acta."
fi
case ":$PATH:" in
  *":$link_dir:"*) ;;
  *) say "Añade $link_dir a tu PATH, por ejemplo: echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc" \
         "Add $link_dir to your PATH, for example: echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc" ;;
esac

if [ "$build_app" = 1 ]; then
  step "App de la barra de menús" "Menu bar app"
  if ask "¿Crear el certificado local y compilar la app? (pide tu contraseña de inicio de sesión una vez)" \
         "Create the local certificate and build the app? (asks for your login password once)"; then
    "$root/scripts/create-signing-cert.sh"
    "$root/scripts/build-menubar.sh"
  fi
fi

step "Instalación terminada" "Installation finished"
say "Siguiente paso: acta probar (o abre la app y usa «Probar micrófono y audio…»), y concede los permisos de micrófono y audio del sistema cuando macOS los pida." \
    "Next: acta probar (or open the app and use «Probar micrófono y audio…»), and grant microphone and system audio access when macOS asks."
if [ "$claude_missing" = 1 ]; then
  say "Recuerda instalar Claude Code: sin él solo se transcribe (acta stop --solo-local)." \
      "Remember to install Claude Code: without it acta only transcribes (acta stop --solo-local)."
fi
