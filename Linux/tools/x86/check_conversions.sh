#!/bin/bash
# In a new x86_64 Ubuntu container on a Mac: installs the packages and types the rows of <sets folder>. Rosetta has no seccomp,
# without which the programs do not run: first that they refuse, then, with the calls stood in for, what they convert to.
# Usage: check_conversions.sh <models package> <folder of the other packages> <an older tar> <sets folder> <out folder, new> <sets>...
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
models=$1 packages=$2 tar=$3 sets=$4 out=$5
shift 5
mkdir "$out"
install -m 755 "$tar" /usr/local/bin/tar
apt-get update > "$out/update.log" 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install -y gcc libc6-dev "$models" "$packages"/ogura-server_*.deb "$packages"/ibus-ogura_*.deb > "$out/install.log" 2>&1
/usr/libexec/ogura/ogura-cli --cpu devices || echo "without seccomp: ended with $?"
gcc -shared -fPIC -o /var/tmp/no_seccomp.so "$here/no_seccomp.c"
export LD_PRELOAD=/var/tmp/no_seccomp.so
for set in "$@"; do
  /usr/libexec/ogura/ogura-cli --cpu --wait sentences "$sets/$set.tsv" "$out/$set.jsonl" 2> "$out/$set.err"
done
wc -l "$out"/*.jsonl | tail -n 1
