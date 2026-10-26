#!/bin/bash
# In an x86_64 Ubuntu container on a Mac (docker run --platform linux/amd64: Rosetta): the build tools, then the packages.
# tar of Ubuntu 26.04 does not run under Rosetta ("Function not implemented"); <an older tar>, of Ubuntu 24.04, stands in for it.
# Usage: build.sh <tree: this folder (Linux) of the repository> <an older tar> <folder of builds>
set -euo pipefail
tree=$1 tar=$2 work=$3
export DEBIAN_FRONTEND=noninteractive DESKTOP=0
install -m 755 "$tar" /usr/local/bin/tar
apt-get update
apt-get install -y sudo procps curl ca-certificates gnupg lsb-release
bash "$tree/tools/vm/provision.sh"
git config --global --add safe.directory '*'
bash "$tree/tools/build_llama.sh" "$work"
OGURA_WORK=$work bash "$tree/packaging/build_deb.sh" "$work/stage" "$work/packages"
