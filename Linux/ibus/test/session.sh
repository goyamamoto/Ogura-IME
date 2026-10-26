#!/bin/bash
# Run by test_engine.sh in a session bus of its own: IBus's daemon with the engine of the build, then the test.
here=$(cd "$(dirname "$0")" && pwd)
ibus-daemon --address="unix:path=$OGURA_TEST_PLACE/ibus.sock" --panel=disable --config=disable --emoji-extension=disable --cache=none --verbose > "$OGURA_TEST_PLACE/ibus.log" 2>&1 &
daemon=$!
export IBUS_ADDRESS="unix:path=$OGURA_TEST_PLACE/ibus.sock"
for _ in $(seq 100); do
  [[ -S $OGURA_TEST_PLACE/ibus.sock ]] && break
  sleep 0.1
done
python3 "$here/test_engine.py"
code=$?
kill $daemon
# This test's server only: another server of the user (a desktop session's) stays
python3 "$here/../../tools/vm/stop_own_server.py"
exit $code
