#!/bin/bash
# Types into the text field of app.py on an X11 screen without a display (Xvfb, openbox), with Ogura in fcitx5 as
# installed, in a session bus and a new folder of its own (nothing is deleted).
# Steps: text to type (xdotool), key:<key symbol>, wait:<seconds>, shot:<name>
# Usage: x11.sh <steps>...
if [[ -z ${OGURA_CHECK_PLACE:-} ]]; then
  export OGURA_CHECK_PLACE=$(mktemp -d /tmp/ogura-x11.XXXXXX)
  mkdir -m 700 "$OGURA_CHECK_PLACE/run"
  export XDG_RUNTIME_DIR=$OGURA_CHECK_PLACE/run XDG_CONFIG_HOME=$OGURA_CHECK_PLACE/config XDG_DATA_HOME=$OGURA_CHECK_PLACE/data XDG_CACHE_HOME=$OGURA_CHECK_PLACE/cache
  export LANG=ja_JP.UTF-8 LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11 GTK_IM_MODULE=fcitx XMODIFIERS=@im=fcitx GTK_USE_PORTAL=0
  timeout 180 xvfb-run -a -s "-screen 0 1280x800x24" dbus-run-session -- bash "$0" "$@" > "$OGURA_CHECK_PLACE/session.log" 2>&1
  echo "in $OGURA_CHECK_PLACE, what the text field received:"
  cat "$OGURA_CHECK_PLACE/app.log"
  exit
fi
here=$(cd "$(dirname "$0")" && pwd)
place=$OGURA_CHECK_PLACE
mkdir -p "$XDG_CONFIG_HOME/fcitx5"
cat > "$XDG_CONFIG_HOME/fcitx5/profile" <<'PROFILE'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=ogura

[Groups/0/Items/0]
Name=ogura
Layout=

[GroupOrder]
0=Default
PROFILE
openbox > "$place/openbox.log" 2>&1 &
fcitx5 > "$place/fcitx5.log" 2>&1 &
fcitx=$!
sleep 3
python3 "$here/app.py" "$place/app.log" > "$place/app.err" 2>&1 &
app=$!
for _ in $(seq 60); do
  grep -q ready "$place/app.log" 2>/dev/null && break
  sleep 0.5
done
sleep 2
for step in "$@"; do
  case $step in
    key:*) xdotool key "${step#key:}" ;;
    wait:*) sleep "${step#wait:}" ;;
    shot:*) import -window root "$place/${step#shot:}.png" ;;
    *) xdotool type --delay 100 "$step" ;;
  esac
done
sleep 1
kill $app $fcitx
# This check's server only: another server of the user (a desktop session's) stays
python3 "$here/../stop_own_server.py"
