#!/bin/zsh
# Builds a self-contained whisper-cli (static, Metal shaders embedded) for macOS 13.3+ (the matrix routines it uses arrived in 13.3).
# Usage: tools/build-whisper.sh   -> vendor/whisper-cli
set -euo pipefail
ROOT="${0:A:h:h}"; TAG=v1.9.6; WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git -c advice.detachedHead=false clone -q --depth 1 --branch $TAG https://github.com/ggml-org/whisper.cpp "$WORK/src"
CMAKE=(cmake); command -v cmake >/dev/null || CMAKE=(uvx cmake)
"${CMAKE[@]}" -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.3 -DCMAKE_OSX_ARCHITECTURES=arm64 -DGGML_NATIVE=OFF \
  -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF >/dev/null
"${CMAKE[@]}" --build "$WORK/build" -j4 --target whisper-cli >/dev/null
mkdir -p "$ROOT/vendor"; cp "$WORK/build/bin/whisper-cli" "$ROOT/vendor/whisper-cli.new"
mv -f "$ROOT/vendor/whisper-cli.new" "$ROOT/vendor/whisper-cli"
otool -L "$ROOT/vendor/whisper-cli"
