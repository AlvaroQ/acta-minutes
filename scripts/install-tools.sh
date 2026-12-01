#!/usr/bin/env bash
# Builds the two recorders into vendor/bin: audiotee (Core Audio process tap CLI, MIT,
# from a pinned commit) and acta-mic (tools/acta-mic.swift, the microphone recorder).
# Nothing is installed outside this repository.
set -euo pipefail

REPO_URL="https://github.com/makeusabrew/audiotee.git"
PINNED_COMMIT="56ac954369a09318e46b88a6eec33c2d2b0d32a3"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
src="$root/vendor/src/audiotee"
bin="$root/vendor/bin"

command -v swift >/dev/null || { echo "swift no encontrado: instala las Xcode Command Line Tools" >&2; exit 1; }
mkdir -p "$bin"

swiftc -O "$root/tools/acta-mic.swift" -o "$bin/acta-mic"
echo "acta-mic instalado en $bin/acta-mic"

if [ ! -d "$src/.git" ]; then
  mkdir -p "$(dirname "$src")"
  git clone --quiet "$REPO_URL" "$src"
fi
git -C "$src" fetch --quiet origin
git -C "$src" checkout --quiet "$PINNED_COMMIT"

swift build --package-path "$src" -c release
cp "$src/.build/release/audiotee" "$bin/audiotee"
echo "audiotee instalado en $bin/audiotee"
