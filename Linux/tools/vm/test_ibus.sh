#!/bin/bash
# Runs the IBus engine's test in the VM, against the engine and the server built there, in a place of its own: its own
# session bus, IBus daemon, socket, settings and learning data. The place is new each time and stays, to be looked at.
# Usage: test_ibus.sh [<folder of builds, ~/ogura by default>]
set -u
work=${1:-$HOME/ogura}
source=$(cd "$(dirname "$0")/../.." && pwd)
place=$(mktemp -d "${TMPDIR:-/tmp}/ogura-ibus-test.XXXXXX")
mkdir -p "$place/component" "$place/run"
chmod 700 "$place/run"
sed "s#<exec>.*</exec>#<exec>$work/ibus-build/src/ibus-engine-ogura --ibus</exec>#" "$work/ibus-build/src/ogura.xml" > "$place/component/ogura.xml"
export OGURA_TEST_PLACE=$place IBUS_COMPONENT_PATH=$place/component
export XDG_RUNTIME_DIR=$place/run XDG_CONFIG_HOME=$place/config XDG_DATA_HOME=$place/data XDG_CACHE_HOME=$place/cache
export OGURA_SERVER=$work/server-zenzai/release/ogura-server OGURA_RESOURCES=${OGURA_RESOURCES:-$source/build/models} OGURA_BACKENDS=$work/llama/backends
timeout 180 dbus-run-session -- bash "$source/ibus/test/session.sh" 2> "$place/stderr.log"
code=$?
echo "what it wrote is in $place"
exit $code
