#!/bin/zsh
# Builds a self-contained whisper-cli (static, Metal shaders embedded) for macOS 13.3+ (the matrix routines it uses arrived in 13.3).
# Also builds the small program that finds where someone speaks, and fetches its model (Silero VAD).
# Usage: tools/build-whisper.sh   -> vendor/whisper-cli, vendor/whisper-vad-speech-segments, vendor/ggml-silero-v6.2.0.bin
set -euo pipefail
ROOT="${0:A:h:h}"; TAG=v1.9.6; WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git -c advice.detachedHead=false clone -q --depth 1 --branch $TAG https://github.com/ggml-org/whisper.cpp "$WORK/src"
CMAKE=(cmake); command -v cmake >/dev/null || CMAKE=(uvx cmake)
"${CMAKE[@]}" -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.3 -DCMAKE_OSX_ARCHITECTURES=arm64 -DGGML_NATIVE=OFF \
  -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF >/dev/null
"${CMAKE[@]}" --build "$WORK/build" -j4 --target whisper-cli whisper-vad-speech-segments >/dev/null
curl -fsSL --retry 5 -o "$WORK/build/bin/ggml-silero-v6.2.0.bin" https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v6.2.0.bin
echo "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987  $WORK/build/bin/ggml-silero-v6.2.0.bin" | shasum -a 256 -c -
mkdir -p "$ROOT/vendor"
for f in whisper-cli whisper-vad-speech-segments ggml-silero-v6.2.0.bin; do cp "$WORK/build/bin/$f" "$ROOT/vendor/$f.new"; mv -f "$ROOT/vendor/$f.new" "$ROOT/vendor/$f"; done
otool -L "$ROOT/vendor/whisper-cli"
