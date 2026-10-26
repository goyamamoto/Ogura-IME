#!/bin/bash
# Run in the VM by create.sh, in the folder of the packages: the desktop, the packages as a user installs them, and a
# desktop that opens logged in, in Japanese, with Ogura among the input sources.
set -euo pipefail
apt() { sudo DEBIAN_FRONTEND=noninteractive apt-get -y -o DPkg::Lock::Timeout=900 "$@"; }
sha256sum --check --quiet SHA256SUMS
cloud-init status --wait || true
apt update
# Without Firefox, a snap: its download from another server can stop the installation
apt install ubuntu-desktop-minimal firefox- language-pack-ja language-pack-gnome-ja fonts-noto-cjk gnome-text-editor
apt install ./ogura-models_*.deb ./ogura-server_*.deb ./ibus-ogura_*.deb

sudo update-locale LANG=ja_JP.UTF-8
sudo systemctl set-default graphical.target
sudo tee /etc/gdm3/custom.conf > /dev/null <<CONF
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=$USER
CONF
# The user has no password: the screen must not lock. Ogura is the input source a login starts with
sudo tee /usr/share/glib-2.0/schemas/90_ogura-trial.gschema.override > /dev/null <<'SCHEMA'
[org.gnome.desktop.input-sources]
sources=[('ibus','ogura'),('xkb','us')]
[org.gnome.desktop.screensaver]
lock-enabled=false
[org.gnome.desktop.session]
idle-delay=uint32 0
[org.gnome.settings-daemon.plugins.power]
sleep-inactive-ac-type='nothing'
SCHEMA
sudo glib-compile-schemas /usr/share/glib-2.0/schemas
mkdir -p ~/.config
echo yes > ~/.config/gnome-initial-setup-done
