#!/bin/bash
# Fetches and builds everything Hush needs. This is the only step that uses the internet:
# the app itself is blocked from the network by macOS.
set -euo pipefail
cd "$(dirname "$0")/.."

WHISPER_TAG=v1.9.6
WHISPER_COMMIT=96ec4d9823e9d0211944172da35f9f29134af990
MODEL=ggml-large-v3-turbo-q5_0.bin
MODEL_SHA=394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2

if [ ! -d vendor/whisper.cpp ]; then
  echo "Fetching whisper.cpp $WHISPER_TAG…"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$WHISPER_TAG" https://github.com/ggml-org/whisper.cpp vendor/whisper.cpp
fi
[ "$(git -C vendor/whisper.cpp rev-parse HEAD)" = "$WHISPER_COMMIT" ] || { echo "whisper.cpp is not the pinned commit. Delete vendor/whisper.cpp and run again."; exit 1; }

mkdir -p models
if [ ! -f "models/$MODEL" ]; then
  echo "Downloading the Whisper model (547 MB)…"
  curl -fL --progress-bar -o "models/$MODEL.part" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$MODEL"
  mv "models/$MODEL.part" "models/$MODEL"
fi
echo "$MODEL_SHA  models/$MODEL" | shasum -a 256 -c - >/dev/null || { echo "The model file does not match its checksum. Delete models/$MODEL and run again."; exit 1; }

if [ ! -f vendor/lib/.built-$WHISPER_COMMIT ]; then
  CMAKE=$(command -v cmake || true)
  if [ -z "$CMAKE" ]; then
    # Kept inside this folder, so nothing is installed on your Mac.
    python3 -m venv vendor/tools
    vendor/tools/bin/pip install -q --disable-pip-version-check "cmake==3.31.6"
    CMAKE=$PWD/vendor/tools/bin/cmake
  fi
  echo "Building whisper.cpp…"
  # GGML_NATIVE=OFF: build for every Apple silicon Mac, not just this one.
  "$CMAKE" -S vendor/whisper.cpp -B vendor/build -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_METAL_EMBED_LIBRARY=ON \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF >vendor/build.log 2>&1 \
    && "$CMAKE" --build vendor/build -j >>vendor/build.log 2>&1 || { tail -30 vendor/build.log; exit 1; }
  mkdir -p vendor/lib vendor/include
  cp vendor/whisper.cpp/include/*.h vendor/whisper.cpp/ggml/include/*.h vendor/include/
  find vendor/build -name '*.a' -exec cp {} vendor/lib/ \;
  touch "vendor/lib/.built-$WHISPER_COMMIT"
fi
echo "Setup done."
