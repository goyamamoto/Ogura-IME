#!/bin/bash
# Makes a VM to try Ogura in on a Mac: a new Ubuntu 26.04 with the desktop, the packages given and nothing of the builds.
# Its window opens when it starts (limactl start <name>), logged in. Stops when a VM of that name is there already.
# Usage: create.sh <name of the VM> <folder of the packages>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
name=$1
packages=$2
if limactl list --quiet | grep -qx "$name"; then
  echo "a VM named $name is there already: give a new name"
  exit 1
fi
# A user of an ordinary number (the desktop does not count the Mac's 501 as a person), and no window until it is ready
limactl create --tty=false --name="$name" --cpus=6 --memory=8 --disk=60 --mount-none \
  --set '.user.name = "ogura" | .user.uid = 1000 | .video.display = "none" | .containerd.user = false' template:ubuntu-26.04
limactl start --tty=false "$name"
limactl shell --workdir / "$name" mkdir /var/tmp/ogura-packages
limactl copy "$packages"/*.deb "$packages"/SHA256SUMS "$here/desktop.sh" "$name":/var/tmp/ogura-packages/
limactl shell --workdir /var/tmp/ogura-packages "$name" bash desktop.sh
limactl stop "$name"
limactl edit --tty=false --set '.video.display = "vz"' "$name"
echo "ready: limactl start $name"
