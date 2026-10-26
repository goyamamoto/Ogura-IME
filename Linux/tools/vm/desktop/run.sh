#!/bin/bash
# Runs session.sh in a session bus and a new folder of its own, and says where the folder is (nothing is deleted).
# FRAMEWORK=ibus (by default) or fcitx5; BUILD=<folder of builds> uses the IBus engine and the server built there instead
# of the installed ones.
# Usage: run.sh <steps of type_in_gnome.py>...
here=$(cd "$(dirname "$0")" && pwd)
place=$(mktemp -d /tmp/ogura-desktop.XXXXXX)
mkdir -m 700 "$place/run"
export FRAMEWORK=${FRAMEWORK:-ibus}
if [[ -n ${BUILD:-} ]]; then
  mkdir "$place/component"
  sed "s#<exec>.*</exec>#<exec>$BUILD/ibus-build/src/ibus-engine-ogura --ibus</exec>#" "$BUILD/ibus-build/src/ogura.xml" > "$place/component/ogura.xml"
  export IBUS_COMPONENT_PATH=$place/component:/usr/share/ibus/component
  export OGURA_SERVER=$BUILD/server-zenzai/release/ogura-server OGURA_BACKENDS=$BUILD/llama/backends
  export OGURA_RESOURCES=${OGURA_RESOURCES:-$(cd "$here/../../.." && pwd)/build/models}
fi
export OGURA_CHECK_PLACE=$place XDG_RUNTIME_DIR=$place/run XDG_CONFIG_HOME=$place/config XDG_DATA_HOME=$place/data XDG_CACHE_HOME=$place/cache
export XDG_CURRENT_DESKTOP=GNOME XDG_SESSION_TYPE=wayland LANG=ja_JP.UTF-8 LIBGL_ALWAYS_SOFTWARE=1
# No portal: without a display, the X server waits for it, it for GNOME Shell, and that for the X server
mkdir -p "$XDG_DATA_HOME/dbus-1/services"
for name in org.freedesktop.portal.Desktop org.freedesktop.impl.portal.desktop.gnome; do
  printf '[D-BUS Service]\nName=%s\nExec=/bin/false\n' "$name" > "$XDG_DATA_HOME/dbus-1/services/$name.service"
done
timeout 200 dbus-run-session -- bash "$here/session.sh" "$@" > "$place/session.log" 2>&1
echo "in $place, what the text field received:"
cat "$place/received.log"
