#!/bin/bash
# Saves the sources the packages are built from in a new folder: this repository and the converter (each as the commit
# it stands on, the changes since, and the files not in git), and what was installed in the VM.
# Run on the Mac. Stops when the folder is there already.
#
# Usage: save_sources.sh <new folder> [<name of the Lima VM>]
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
out=$1
if [[ -e $out ]]; then
  echo "$out is there already: name a new folder"
  exit 1
fi
mkdir -p "$out"

# save <name> <git work tree>
save() {
  git -C "$2" rev-parse --verify -q HEAD > "$out/$1.commit" || true
  [[ -s $out/$1.commit ]] && git -C "$2" diff --binary HEAD > "$out/$1.patch"
  git -C "$2" ls-files -z --others --exclude-standard | tar -czf "$out/$1-untracked.tar.gz" -C "$2" --null -T -
}
save ogura "$(cd "$here/.." && pwd)"
save converter "$here/converter/AzooKeyKanaKanjiConverter"
git -C "$here/build/llama.cpp" rev-parse HEAD > "$out/llama.cpp.commit"
# llama.cpp's repository (build_llama.sh checks its commit): `git checkout -f` brings the files back
tar -czf "$out/llama.cpp-repository.tar.gz" -C "$here/build/llama.cpp" .git
# The converter with its dictionaries (submodules), without the changes of converter.patch
converter=$here/converter/AzooKeyKanaKanjiConverter
git -C "$converter" archive --format=tar.gz -o "$out/converter.tar.gz" HEAD
git -C "$converter" submodule status > "$out/converter.submodules"
for name in azooKey_dictionary_storage azooKey_emoji_dictionary_storage; do
  git -C "$converter/Sources/KanaKanjiConverterModuleWithDefaultDictionary/$name" archive --format=tar.gz -o "$out/$name.tar.gz" HEAD
done
if [[ $# -gt 1 ]]; then
  limactl shell --workdir / "$2" dpkg-query -W > "$out/vm-packages.txt"
  limactl shell --workdir / "$2" /opt/swift/usr/bin/swift --version > "$out/vm-swift.txt" 2>&1
fi
(cd "$out" && shasum -a 256 -- * > SHA256SUMS)
ls -l "$out"
