#!/bin/bash
# Builds azooKey's llama.cpp (b4846, the release the converter is pinned to: an ordinary llama.cpp does not read genmai
# or zenz) as shared libraries, from its source. The libraries for the processor and for the GPU (Vulkan) are apart and
# loaded when the server starts (OGURA_BACKENDS).
# Usage: build_llama.sh <work folder>     → <work folder>/llama/{lib,backends}
set -euo pipefail
script=$(realpath "${BASH_SOURCE[0]}")
work=$1
commit=10131b23ee0dbd9d03dfc618cec9fe3402919277
mkdir -p "$work"
cd "$work"
if [[ ! -d llama.cpp ]]; then
  # A checkout next to this repository's files (build/llama.cpp) saves the download
  source=$(cd "$(dirname "$script")/.." && pwd)/build/llama.cpp
  [[ -d $source ]] || source=https://github.com/azooKey/llama.cpp
  git -c safe.directory='*' clone -q --branch b4846 --depth 1 "$source" llama.cpp 2>/dev/null || cp -R "$source" llama.cpp
fi
[[ $(git -c safe.directory='*' -C llama.cpp rev-parse HEAD) == "$commit" ]]
# Vulkan in single precision only (genmai's values pass half precision's range): applied once, kept in later builds
patch=$(cd "$(dirname "$script")/../.." && pwd)/Tools/patches/llama-cpp-vulkan-fp32.patch
if ! git -c safe.directory='*' -C llama.cpp apply --reverse --check "$patch" 2>/dev/null; then
  git -c safe.directory='*' -C llama.cpp apply "$patch"
fi
case $(uname -m) in
  # A library per kind of processor, from AVX on, the fitting one chosen when it runs. A processor without AVX (some Celeron
  # and Pentium) has none: conversion then does without the language models
  x86_64) processor=(-DGGML_CPU_ALL_VARIANTS=ON) ;;
  # One library at this release: ARMv8.2 with dot products (Raspberry Pi 5, Apple and later cores)
  aarch64) processor=(-DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16) ;;
esac
cmake -S llama.cpp -B build-llama -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DGGML_BACKEND_DL=ON \
  -DGGML_NATIVE=OFF -DGGML_VULKAN=ON -DGGML_OPENMP=ON -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_EXAMPLES=ON -DLLAMA_BUILD_SERVER=OFF -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON '-DCMAKE_INSTALL_RPATH=$ORIGIN' "${processor[@]}"
cmake --build build-llama --target llama llama-bench ggml-vulkan $(ls build-llama | grep -o 'ggml-cpu[a-z0-9-]*' | sort -u | tr '\n' ' ')
mkdir -p llama/lib llama/backends
cp -P build-llama/bin/libllama.so build-llama/bin/libggml.so build-llama/bin/libggml-base.so llama/lib/
cp -P build-llama/bin/libggml-cpu*.so build-llama/bin/libggml-vulkan.so llama/backends/
# The patch is in (its mark is in the library)
grep -q ogura-vulkan-fp32 llama/backends/libggml-vulkan.so
ls -la llama/lib llama/backends
