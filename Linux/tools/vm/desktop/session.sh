#!/bin/bash
# A GNOME session without a display in the VM, with Ogura in IBus (FRAMEWORK=ibus, as Ubuntu comes) or in fcitx5
# (FRAMEWORK=fcitx5), in a new folder of its own (settings, learning data, sockets). Opens the text field of app.py, types
# the given steps and keeps what the field received.
# Usage: session.sh <steps of type_in_gnome.py>...      (needs dbus-run-session: run by run.sh)
here=$(cd "$(dirname "$0")" && pwd)
place=$OGURA_CHECK_PLACE
if [[ $FRAMEWORK == ibus ]]; then
  # ENGINE=<name> uses another of IBus's, to compare
  gsettings set org.gnome.desktop.input-sources sources "[('ibus', '${ENGINE:-ogura}')]"
else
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
fi

# Without the X server: the app is a Wayland one, and without a display the two can wait for each other for ever (X11=1
# starts it all the same)
options=(--no-x11)
[[ ${X11:-0} == 1 ]] && options=()
gnome-shell --headless --wayland "${options[@]}" --unsafe-mode --virtual-monitor 1280x800 > "$place/shell.log" 2>&1 &
shell=$!
for _ in $(seq 60); do
  gdbus call --session --dest org.gnome.Mutter.RemoteDesktop --object-path /org/gnome/Mutter/RemoteDesktop \
    --method org.freedesktop.DBus.Peer.Ping > /dev/null 2>&1 && break
  sleep 0.5
done
export WAYLAND_DISPLAY=$(ls "$XDG_RUNTIME_DIR" | grep -m1 -E '^wayland-[0-9]+$')
echo "wayland display: $WAYLAND_DISPLAY"
# As in a login: the input method starts once the desktop, and the input method it starts itself, are up
sleep 10
if [[ $FRAMEWORK != ibus ]]; then
  fcitx5 --replace > "$place/fcitx5.log" 2>&1 &
  fcitx=$!
  sleep 3
fi
python3 "$here/app.py" "$place/app.log" > "$place/app.err" 2>&1 &
app=$!
for _ in $(seq 40); do
  grep -q ready "$place/app.log" 2>/dev/null && break
  sleep 0.5
done
sleep 4
python3 "$here/type_in_gnome.py" "$place" 'shell:Main.overview.hide()' wait:2 "$@"
sleep 1
cp "$place/app.log" "$place/received.log"
kill $app $fcitx $shell
# This check's server only: another server of the user (a desktop session's) stays
python3 "$here/../stop_own_server.py"
