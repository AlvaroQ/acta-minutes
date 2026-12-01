#!/usr/bin/env bash
# Model comparison: transcribes one real recording with both large-v3-turbo models
# and reports how long each takes, so the faster one can be chosen if it is good enough.
#
# Usage: scripts/f1-prueba.sh <audio-or-video-file> ["glossary sentence"]
set -euo pipefail

input="${1:?Uso: scripts/f1-prueba.sh <fichero de audio o vídeo> [\"glosario\"]}"
glossary="${2:-}"
models_dir="${ACTA_MODELS_DIR:-$HOME/whisper-models}"
vad="$models_dir/ggml-silero-v5.1.2.bin"
out="${F1_OUT:-$PWD/f1-$(basename "${input%.*}")}"

fetch() { # <file name> <base url>
  [ -s "$models_dir/$1" ] && return
  mkdir -p "$models_dir"
  curl -L --fail -C - -o "$models_dir/$1" "$2/$1"
}
fetch ggml-large-v3-turbo-q5_0.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main
fetch ggml-large-v3-turbo.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main
fetch ggml-silero-v5.1.2.bin https://huggingface.co/ggml-org/whisper-vad/resolve/main

mkdir -p "$out"
wav="$out/audio.wav"
# whisper-cli reads 16-bit WAV; 16 kHz mono is what the model expects.
ffmpeg -nostdin -hide_banner -loglevel error -y -i "$input" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$wav"
seconds="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$wav")"

prompt=()
[ -n "$glossary" ] && prompt=(--prompt "$glossary")

for model in ggml-large-v3-turbo-q5_0 ggml-large-v3-turbo; do
  started=$SECONDS
  whisper-cli -m "$models_dir/$model.bin" -f "$wav" -l es --vad -vm "$vad" \
    ${prompt[@]+"${prompt[@]}"} -np -otxt -osrt -of "$out/$model" >/dev/null 2>"$out/$model.log"
  elapsed=$((SECONDS - started))
  awk -v m="$model" -v e="$elapsed" -v d="$seconds" \
    'BEGIN { printf "%-28s %4d s para %.0f s de audio (%.1f min por hora de reunión)\n", m, e, d, e / d * 60 }'
done
echo "Transcripciones para comparar en: $out"
