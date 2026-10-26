#!/bin/bash
# In an x86_64 Ubuntu with a kernel of its own (a VM emulated by QEMU): installs the server's packages and tries the network
# from inside the running server (network_probe.c), by each of the kernel's ways in.
# Usage: check_network.sh <models package> <server package> <out folder, new>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$3
mkdir "$out"
sudo DEBIAN_FRONTEND=noninteractive apt-get update > "$out/update.log" 2>&1
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends gcc libc6-dev "$1" "$2" > "$out/install.log" 2>&1
gcc -O1 -shared -fPIC -o "$out/network_probe.so" "$here/network_probe.c" -lpthread
/usr/libexec/ogura/ogura-cli --cpu devices 2> "$out/devices.err"
OGURA_PROBE_LOG=$out/probe-alone.log LD_PRELOAD=$out/network_probe.so sleep 5
export XDG_RUNTIME_DIR=$out/run
mkdir -m 700 "$XDG_RUNTIME_DIR"
OGURA_PROBE_LOG=$out/probe-server.log LD_PRELOAD=$out/network_probe.so /usr/libexec/ogura/ogura-server --socket "$out/run/ogura.sock" 2> "$out/server.err" &
server=$!
sleep 40
echo "without the server: $(tail -n 1 "$out/probe-alone.log")"
echo "in the server:      $(tail -n 1 "$out/probe-server.log")"
echo "threads by Seccomp mode (2: a filter): $(grep -h ^Seccomp: /proc/$server/task/*/status | sort | uniq -c | tr '\n' ' ')"
kill $server
