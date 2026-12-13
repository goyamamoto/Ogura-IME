#!/bin/bash
# Puts together what the package ogura-models holds, in a new folder:
#   - the two conversion models in Q8_0 and the reading judge's two ONNX models (judge.onnx, and whole.onnx for the
#     choice among whole readings), as this repository's release linux-models-2 has them (made as make_models.sh and
#     tools/reading-judge say); each is checked against its SHA-256
#   - from the repository: the judge's tokenizer and notes, the ScriptModel, the word cuts, and the supplementary
#     dictionary, which must have been built (Tools/build_supplement_dictionary.sh)
# A file already in <downloads> is not downloaded again. OGURA_MODELS_URL names another place to download from.
#
# Usage: prepare_models.sh <downloads> <out folder, new>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
linux=$(cd "$here/../.." && pwd)
resources=$(cd "$linux/../Ogura/Resources" && pwd)
downloads=$1 out=$2
url=${OGURA_MODELS_URL:-https://github.com/goyamamoto/Ogura-IME/releases/download/linux-models-2}
if [[ -e $out ]]; then
  echo "$out is there already: name a new folder"
  exit 1
fi

sha256() {
  if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d ' ' -f 1
}

# released <name in the release> <SHA-256> <place in the package>
released() {
  mkdir -p "$downloads" "$(dirname "$out/$3")"
  [[ -e $downloads/$1 ]] || curl -fL --retry 5 --progress-bar -o "$downloads/$1" "$url/$1"
  if [[ $(sha256 "$downloads/$1") != "$2" ]]; then
    echo "$downloads/$1 is not the expected file (SHA-256)"
    exit 1
  fi
  cp "$downloads/$1" "$out/$3"
}
# The models have the file names that Ogura's Core opens (Q5_K_M), although they are in Q8_0
released genmai-310M-v1.0.0-Q8_0.gguf cc05e57c7e795302d58622f4103a977d135804116963a79dc1810b012ebeb3bd genmai/ggml-model-Q5_K_M.gguf
released zenz-v3.2-small-Q8_0.gguf ffef00ef0708ee138d2be015713c56800765033006b5f4fa3ce03d055994f122 ggml-model-Q5_K_M.gguf
released reading-judge.onnx d88ca89c901bfda854249d45627339c790a94cf5973322a109524e1f2a743d65 ReadingJudge/judge.onnx
released reading-judge-whole.onnx fbf735067a30f2fc201e34594f0461c26a49c731e8db0bfc755ab84b211aae96 ReadingJudge/whole.onnx

for name in README.md LICENSE-apache-2.0.txt tokenizer.json tokenizer_config.json special_tokens_map.json; do
  cp "$resources/ReadingJudge/$name" "$out/ReadingJudge/"
done
cp -R "$resources/ScriptModel" "$out/ScriptModel"
cp -R "$linux/resources/WordCuts" "$out/WordCuts"
if [[ ! -s $resources/Dictionary/supplement/supplement.louds ]]; then
  echo "the supplementary dictionary is not built: Tools/build_supplement_dictionary.sh"
  exit 1
fi
mkdir -p "$out/Dictionary"
cp -R "$resources/Dictionary/supplement" "$out/Dictionary/supplement"
echo "prepared: $out"
