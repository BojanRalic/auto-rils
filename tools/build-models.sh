#!/bin/zsh
# Fetches the two speech models that ship inside the app into vendor/models: English as published, Serbian compressed from 488 to 190 MB.
# Usage: tools/build-models.sh
set -euo pipefail
ROOT="${0:A:h:h}"; OUT="$ROOT/vendor/models"; WORK="$(mktemp -d)"; HF=https://huggingface.co
TAG="$(sed -n 's/.*TAG=\(v[0-9.]*\);.*/\1/p' "$ROOT/tools/build-whisper.sh")"
trap 'rm -rf "$WORK"' EXIT
curl -fL --retry 5 -o "$WORK/en.bin" "$HF/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small.en-q5_1.bin"
curl -fL --retry 5 -o "$WORK/f16.bin" "$HF/rawmind/whisper-small-sr-distill-v3/resolve/07561e38857987fd987d8c06541b943d0c9672d4/ggml-small-sr-distill-v3.bin"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$TAG" https://github.com/ggml-org/whisper.cpp "$WORK/src"
CMAKE=(cmake); command -v cmake >/dev/null || CMAKE=(uvx cmake)
"${CMAKE[@]}" -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=OFF -DWHISPER_BUILD_TESTS=OFF >/dev/null
"${CMAKE[@]}" --build "$WORK/build" -j4 --target whisper-quantize >/dev/null
"$WORK/build/bin/whisper-quantize" "$WORK/f16.bin" "$WORK/sr.bin" q5_1 >/dev/null
(cd "$WORK" && shasum -a 256 -c <<S
bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30  en.bin
c2e01199811f67cda86cb7250677175df009a4bd4b7c363da6b73165516bdaf7  sr.bin
S
)
mkdir -p "$OUT"; mv "$WORK/en.bin" "$OUT/ggml-small.en-q5_1.bin"; mv "$WORK/sr.bin" "$OUT/ggml-small-sr-distill-v3-q5_1.bin"
