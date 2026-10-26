#!/bin/bash
# Runs the addon's test in the VM, against the server built there (with Zenzai), in a place of its own: its own socket,
# settings and learning data.
# Usage: test_addon.sh [<folder of builds, ~/ogura by default>]
set -u
work=${1:-$HOME/ogura}
source=$(cd "$(dirname "$0")/../.." && pwd)
# A new folder each time, left where it is: what the test wrote can be looked at
place=$(mktemp -d "${TMPDIR:-/tmp}/ogura-addon-test.XXXXXX")
export XDG_RUNTIME_DIR=$place XDG_CONFIG_HOME=$place/config XDG_DATA_HOME=$place/data
export OGURA_SERVER=$work/server-zenzai/release/ogura-server OGURA_RESOURCES=${OGURA_RESOURCES:-$source/build/models} OGURA_BACKENDS=$work/llama/backends
chmod 700 "$place"
cmake --build "$work/fcitx5-build" 2>&1 | grep -E "error|warning: unused"
timeout 120 "$work/fcitx5-build/test/testogura" 2> "$place/stderr.log"
code=$?
# This test's server only: another server of the user (a desktop session's) stays
python3 "$source/tools/vm/stop_own_server.py"
cp "$place/stderr.log" "$work/test-addon.err"; grep -E "Crash|crashed|^[0-9]+ .* in |Fatal|Thread .* crashed" "$place/stderr.log" | head -40
echo "what it wrote is in $place: $(find "$place" -type f | sed "s#$place/##" | tr '\n' ' ')"
exit $code
