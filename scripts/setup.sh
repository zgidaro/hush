#!/bin/bash
# Fetches and builds everything Hush needs. This is the only step that uses the internet:
# the app itself is blocked from the network by macOS.
set -euo pipefail
cd "$(dirname "$0")/.."

WHISPER_TAG=v1.9.6
WHISPER_COMMIT=96ec4d9823e9d0211944172da35f9f29134af990
# The llama.cpp that this whisper.cpp is made to be built with (see its examples/talk-llama/CMakeLists.txt).
# Change both together: they share one copy of ggml.
LLAMA_TAG=b12387
LLAMA_COMMIT=a956a852c9c8bc1fb07206364838ddef299178c0

source_code() { # name, tag, commit
  if [ ! -d "vendor/$1" ]; then
    echo "Fetching $1 ${2}…"
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$2" "https://github.com/ggml-org/$1" "vendor/$1"
  fi
  [ "$(git -C "vendor/$1" rev-parse HEAD)" = "$3" ] || { echo "$1 is not the pinned commit. Delete vendor/$1 and run again."; exit 1; }
}
source_code whisper.cpp "$WHISPER_TAG" "$WHISPER_COMMIT"
source_code llama.cpp "$LLAMA_TAG" "$LLAMA_COMMIT"

fetch() { # file, url, checksum
  mkdir -p models
  if [ ! -f "models/$1" ]; then
    echo "Downloading ${1}…"
    curl -fL --progress-bar -o "models/$1.part" "$2/$1"
    mv "models/$1.part" "models/$1"
  fi
  echo "$3  models/$1" | shasum -a 256 -c - >/dev/null || { echo "models/$1 does not match its checksum. Delete it and run again."; exit 1; }
}
# Moondream only publishes its own format, so this is a conversion made by someone else. Every weight in it was
# compared with moondream/parakeet-ultra, and the checksum makes sure it stays that exact file.
fetch ggml-parakeet-ultra-q8_0.bin https://huggingface.co/s1lvrn0/parakeet-ultra-ggml/resolve/6892c8e7e9ce9951403c9e875bcf0b14d423573b 0ec111f8124874c0ec43fe263ae84043e3ee7b2049fd37539ab55be6e1cf8b7b
# Writes the meeting notes.
fetch gemma-4-E4B_q4_0-it.gguf https://huggingface.co/google/gemma-4-E4B-it-qat-q4_0-gguf/resolve/4b4a2c1d584be7264f87aac328a1bc739ce81b6c 676c35070db6dbe52f93e9c864ee0fba4eddea94b9c875d9cb10daff453fbaee

BUILT=vendor/lib/.built-$WHISPER_COMMIT-$LLAMA_COMMIT
if [ ! -f "$BUILT" ]; then
  CMAKE=$(command -v cmake || true)
  if [ -z "$CMAKE" ]; then
    # Kept inside this folder, so nothing is installed on your Mac.
    python3 -m venv vendor/tools
    vendor/tools/bin/pip install -q --disable-pip-version-check "cmake==3.31.6"
    CMAKE=$PWD/vendor/tools/bin/cmake
  fi
  echo "Building whisper.cpp and llama.cpp…"
  rm -rf vendor/build vendor/lib vendor/include
  # GGML_NATIVE=OFF: build for every Apple silicon Mac, not just this one.
  "$CMAKE" -S scripts -B vendor/build -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_METAL_EMBED_LIBRARY=ON \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF \
    -DLLAMA_BUILD_COMMON=OFF -DLLAMA_OPENSSL=OFF >vendor/build.log 2>&1 \
    && "$CMAKE" --build vendor/build -j >>vendor/build.log 2>&1 || { tail -30 vendor/build.log; exit 1; }
  mkdir -p vendor/lib vendor/include
  cp vendor/whisper.cpp/include/*.h vendor/whisper.cpp/ggml/include/*.h vendor/llama.cpp/include/*.h vendor/include/
  find vendor/build -name '*.a' -exec cp {} vendor/lib/ \;
  touch "$BUILT"
fi
echo "Setup done."
