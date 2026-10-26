#!/bin/bash
# Writes the conversion models' weights again in another quantization (their values change only by the new one's rounding),
# into a new folder. An existing file is left as it is.
# Usage: requantize.sh <folder of builds> <models folder> <out folder> <type, such as Q8_0>
set -eu
work=$1 models=$2 out=$3 type=$4
export LD_LIBRARY_PATH=$work/llama/lib VK_DRIVER_FILES=/dev/null VK_ICD_FILENAMES=/dev/null
mkdir -p "$out/genmai"
for model in genmai/ggml-model-Q5_K_M.gguf ggml-model-Q5_K_M.gguf; do
  if [[ -e $out/$model ]]; then
    echo "$out/$model is there already"
    continue
  fi
  "$work/build-llama/bin/llama-quantize" --allow-requantize "$models/$model" "$out/$model" "$type" 4 2>&1 | tail -3
done
