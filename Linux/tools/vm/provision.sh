#!/bin/bash
# Prepares the Ubuntu development VM: the build tools, fcitx5 with its headers and test frontend, a GNOME desktop, and the
# Swift toolchain. Run inside the VM; asks for nothing. DESKTOP=0 leaves the desktop out (to build only, as in a container).
# Usage: provision.sh
set -euo pipefail
SWIFT=6.4.3
apt() { sudo DEBIAN_FRONTEND=noninteractive apt-get -y -o DPkg::Lock::Timeout=900 "$@"; }

# The VM's first start installs packages of its own
cloud-init status --wait || true
while pgrep -x apt-get > /dev/null || pgrep -x dpkg > /dev/null; do sleep 3; done

apt update
apt install build-essential clang cmake ninja-build git git-lfs pkg-config gettext unzip curl \
  extra-cmake-modules libvulkan-dev glslc vulkan-tools mesa-vulkan-drivers libgomp1 \
  fcitx5 fcitx5-modules-dev libfcitx5core-dev libfcitx5config-dev libfcitx5utils-dev \
  ibus libibus-1.0-dev gir1.2-ibus-1.0 nlohmann-json3-dev libseccomp-dev libonnxruntime-dev dpkg-dev lintian xvfb dbus-x11 python3-gi \
  libc6-dev libcurl4-openssl-dev libedit2 libgcc-14-dev libncurses-dev libpython3-dev libsqlite3-0 libstdc++-14-dev \
  libxml2-dev libz3-dev tzdata zlib1g-dev binutils-gold
[[ ${DESKTOP:-1} == 0 ]] || apt install ubuntu-desktop-minimal

if [[ ! -x /opt/swift/usr/bin/swift ]]; then
  # Swift's names say the processor for ARM only
  [[ $(uname -m) == aarch64 ]] && arm=-aarch64 || arm=
  name=swift-$SWIFT-RELEASE-ubuntu26.04$arm
  base=https://download.swift.org/swift-$SWIFT-release/ubuntu2604$arm/swift-$SWIFT-RELEASE
  curl -fsSL --retry 5 --retry-all-errors -o /var/tmp/swift.tar.gz.sig "$base/$name.tar.gz.sig"
  # The keys come compressed whether asked or not: --compressed has curl unpack them
  curl -fsSL --compressed --retry 5 --retry-all-errors https://swift.org/keys/all-keys.asc | gpg --import -
  # More than 1 GB: a connection cut off goes on where it was
  for try in $(seq 20); do
    gpg --verify /var/tmp/swift.tar.gz.sig /var/tmp/swift.tar.gz 2> /dev/null && break
    curl -fsSL -C - -o /var/tmp/swift.tar.gz "$base/$name.tar.gz" || sleep 5
  done
  gpg --verify /var/tmp/swift.tar.gz.sig /var/tmp/swift.tar.gz
  sudo mkdir -p /opt/swift
  sudo tar -xzf /var/tmp/swift.tar.gz -C /opt/swift --strip-components=1
fi
/opt/swift/usr/bin/swift --version
dpkg-query -W fcitx5 libfcitx5core-dev ibus
