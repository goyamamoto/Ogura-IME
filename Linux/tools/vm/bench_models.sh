#!/bin/bash
# How fast llama.cpp reads the conversion models on this machine's processor, for several numbers of threads (tokens a
# second: pp32 reads 32 tokens at once, as a conversion's check does).
# Usage: bench_models.sh <folder of builds> <models folder>
work=$1
models=$2
# No Vulkan: in a VM it is a processor made to look like a graphics processor
export LD_LIBRARY_PATH=$work/llama/lib VK_DRIVER_FILES=/dev/null VK_ICD_FILENAMES=/dev/null
cd "$work/llama/backends" || exit 1
for model in genmai/ggml-model-Q5_K_M.gguf ggml-model-Q5_K_M.gguf; do
  "$work/build-llama/bin/llama-bench" -m "$models/$model" -ngl 0 -t 1,2,4,6,8 -p 32 -n 0 -r 3
done
