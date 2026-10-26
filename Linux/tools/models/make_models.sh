#!/bin/bash
# Makes the two conversion models of the package, in Q8_0, from what their authors publish:
#   genmai           subdiox/genmai-310M v1.0.0, model.safetensors (single precision)
#   zenz-v3.2-small  Miwa-Keita/zenz-v3.2-small-gguf, ggml-model-Q5_K_M.gguf (all that its author publishes)
# genmai's metadata comes from the GGUF of Ogura for the Mac (release genmai-0.1.1-gguf of Ogura-IME). What is not in
# <originals> yet is downloaded; every file is checked against its SHA-256, and so are the results. The models have the
# file names that Ogura's Core opens (Q5_K_M), although they are in Q8_0.
#
# Usage: PYTHON=<python with requirements.txt> make_models.sh <originals> <out folder, new>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
originals=$1 out=$2
if [[ -e $out ]]; then
  echo "$out is there already: name a new folder"
  exit 1
fi

sha256() {
  if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d ' ' -f 1
}

# check <file> <SHA-256>
check() {
  if [[ $(sha256 "$1") != "$2" ]]; then
    echo "$1 is not the expected file (SHA-256)"
    exit 1
  fi
}

# original <path under originals> <address> <SHA-256>
original() {
  mkdir -p "$(dirname "$originals/$1")"
  [[ -e $originals/$1 ]] || curl -fL --retry 5 --progress-bar -o "$originals/$1" "$2"
  check "$originals/$1" "$3"
}
original genmai-310M-v1.0.0/model.safetensors \
  https://huggingface.co/subdiox/genmai-310M/resolve/v1.0.0/model.safetensors \
  d44679bed94faf1e8baa4edf7a4d0bc57c5664d8094afb7688feed98fc0f279b
original zenz-v3.2-small-gguf/ggml-model-Q5_K_M.gguf \
  https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/main/ggml-model-Q5_K_M.gguf \
  29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673
original genmai-0.1.1-gguf/ggml-model-Q5_K_M.gguf \
  https://github.com/goyamamoto/Ogura-IME/releases/download/genmai-0.1.1-gguf/ggml-model-Q5_K_M.gguf \
  9a8cf1f263eae85ab78962c4c04c13c03a5112365094d46421576f2f8103213c

mkdir -p "$out/genmai"
"$PYTHON" "$here/genmai_q8.py" "$originals/genmai-0.1.1-gguf/ggml-model-Q5_K_M.gguf" \
  "$originals/genmai-310M-v1.0.0/model.safetensors" "$out/genmai/ggml-model-Q5_K_M.gguf"
"$PYTHON" "$here/../requantize_q8.py" "$originals/zenz-v3.2-small-gguf/ggml-model-Q5_K_M.gguf" "$out/ggml-model-Q5_K_M.gguf"
while read -r sum name; do
  check "$out/$name" "$sum"
done < "$here/SHA256SUMS"
echo "made: $out"
