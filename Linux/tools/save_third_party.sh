#!/bin/bash
# Saves the Swift libraries the server is built with, at the revisions of server/Package.resolved, as git bundles (a bundle
# is cloned as a repository is). The converter and llama.cpp are in save_sources.sh. Run in the VM after a build. Stops when
# the folder is there already.
#
# Usage: save_third_party.sh <new folder> [<folder of builds, ~/ogura by default>]
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
out=$1
work=${2:-$HOME/ogura}
git() { command git -c safe.directory='*' "$@"; }
if [[ -e $out ]]; then
  echo "$out is there already: name a new folder"
  exit 1
fi
mkdir -p "$out"
python3 -I - "$here/server/Package.resolved" > "$out/revisions.txt" <<'PYTHON'
import json
import sys

for pin in json.load(open(sys.argv[1]))["pins"]:
    print(pin["identity"], pin["location"], pin["state"]["revision"])
PYTHON
while read -r name location revision; do
  for repository in "$work"/server-package/repositories/*; do
    if git -C "$repository" cat-file -e "$revision^{commit}" 2> /dev/null; then
      git -C "$repository" bundle create -q "$out/$name.bundle" --all
      break
    fi
  done
  test -s "$out/$name.bundle"
done < "$out/revisions.txt"
(cd "$out" && sha256sum -- * > SHA256SUMS)
cat "$out/revisions.txt"
ls -l "$out"
