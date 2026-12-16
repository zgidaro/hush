# Builds the two engines Hush uses, sharing one copy of ggml: whisper.cpp's, which runs Parakeet, and llama.cpp's,
# which writes meeting notes.
cmake_minimum_required(VERSION 3.14)
project(hush-engines C CXX)
add_subdirectory(../vendor/whisper.cpp whisper)
add_subdirectory(../vendor/llama.cpp llama)
