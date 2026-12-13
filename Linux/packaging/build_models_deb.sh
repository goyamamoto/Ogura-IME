#!/bin/bash
# Builds ogura-models: the models and the dictionaries, the same for every processor and release. Stages into a new
# folder and stops when that folder is there already; it deletes nothing.
#
# Usage: build_models_deb.sh <staging folder, new> <out folder> [<models folder, build/models (tools/models/make_models.sh) by default>]
set -euo pipefail
umask 022
stage=$1
out=$2
source=$(cd "$(dirname "$0")/.." && pwd)
models=${3:-$source/build/models}
version=$(cat "$source/packaging/VERSION")

if [[ -e $stage ]]; then
  echo "$stage is there already: name a new folder"
  exit 1
fi
root=$stage/ogura-models
install -d "$root/DEBIAN" "$root/usr/share/ogura" "$root/usr/share/doc/ogura-models" "$out"
(cd "$models" && find -L . -type f ! -name .gitignore -exec install -D -m 644 {} "$root/usr/share/ogura/{}" \;)
install -m 644 "$source/packaging/copyright-models" "$root/usr/share/doc/ogura-models/copyright"
for needed in ggml-model-Q5_K_M.gguf genmai/ggml-model-Q5_K_M.gguf ScriptModel/tagger.bin ScriptModel/capital_names.tsv ScriptModel/common_words.tsv \
  ReadingJudge/judge.onnx ReadingJudge/whole.onnx Dictionary/supplement/supplement.louds WordCuts/phrases.tsv; do
  test -s "$root/usr/share/ogura/$needed"
done
cat > "$root/DEBIAN/control" <<CONTROL
Package: ogura-models
Version: $version
Architecture: all
Maintainer: Go Yamamoto <go.yamamoto.public@gmail.com>
Section: utils
Priority: optional
Description: models and dictionaries of Ogura
 The language models, the dictionaries and the model that tells English words
 from Japanese, for the input method Ogura.
CONTROL
# The models do not get smaller
dpkg-deb --root-owner-group -Znone --build "$root" "$out/ogura-models_${version}_all.deb"
