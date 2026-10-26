#!/bin/bash
# Builds the packages of this Ubuntu: ogura-server (the server and llama.cpp's libraries, from what build_llama.sh made),
# ibus-ogura and fcitx5-ogura (the input methods). Every run stages into a new folder and stops when that folder is there
# already; it deletes nothing.
#
# Usage: OGURA_WORK=<folder of builds, not in the home folder> build_deb.sh <staging folder, new> <out folder>
set -euo pipefail
umask 022
stage=$1
out=$2
source=$(cd "$(dirname "$0")/.." && pwd)
work=${OGURA_WORK:-$HOME/ogura}
arch=$(dpkg --print-architecture)
multiarch=$(dpkg-architecture -qDEB_HOST_MULTIARCH)
version=$(cat "$source/packaging/VERSION")
full=$version~ubuntu$(. /etc/os-release && echo "$VERSION_ID")
export PATH=/opt/swift/usr/bin:$PATH OGURA_ZENZAI=1
[[ -d $source/converter/AzooKeyKanaKanjiConverter ]] && export OGURA_CONVERTER=$source/converter/AzooKeyKanaKanjiConverter

if [[ -e $stage ]]; then
  echo "$stage is there already: name a new folder"
  exit 1
fi
mkdir -p "$stage/debian" "$out"
echo "Source: ogura" > "$stage/debian/control"

# needs <binaries>...: the packages they need. llama.cpp's own libraries are in ogura-server
needs() {
  (cd "$stage" && dpkg-shlibdeps -O --ignore-missing-info -l"$stage/ogura-server/usr/lib/ogura" "$@") | sed 's/^shlibs:Depends=//'
}

# package <name> <depends> <the rest of the control file>: from what is staged in <stage>/<name>
package() {
  local root=$stage/$1
  install -d "$root/DEBIAN"
  install -D -m 644 "$source/packaging/copyright" "$root/usr/share/doc/$1/copyright"
  cat > "$root/DEBIAN/control" <<CONTROL
Package: $1
Version: $full
Architecture: $arch
Maintainer: Go Yamamoto <go.yamamoto.public@gmail.com>
Section: utils
Priority: optional
Depends: $2
$3
CONTROL
  # The programs keep the names of the folders they were built in
  if grep -rlaF -e "$HOME/" -e /Users/ "$root"; then
    echo "the files above name the builder's own folder: build in another (OGURA_WORK, build_llama.sh)"
    exit 1
  fi
  dpkg-deb --root-owner-group --build "$root" "$out/$1_${full}_$arch.deb"
}

# The server, with Swift's library in it and llama.cpp found next to it. Swift's C++ support is only in the folder of the
# shared libraries (as static ones)
swift=(swift build -c release --package-path "$source/server" --scratch-path "$work/server-package" --static-swift-stdlib
  -Xlinker -L/opt/swift/usr/lib/swift/linux -Xlinker "-L$work/llama/lib" -Xlinker -rpath -Xlinker '$ORIGIN/../../lib/ogura')
"${swift[@]}" --product ogura-server
"${swift[@]}" --product ogura-cli
products=$("${swift[@]}" --show-bin-path)
root=$stage/ogura-server
install -d "$root/usr/libexec/ogura" "$root/usr/lib/ogura/backends"
install -m 755 -s "$products/ogura-server" "$products/ogura-cli" "$root/usr/libexec/ogura/"
cp -R "$products"/*.bundle "$root/usr/libexec/ogura/"
install -m 644 -s "$work"/llama/lib/*.so "$root/usr/lib/ogura/"
install -m 644 -s "$work"/llama/backends/*.so "$root/usr/lib/ogura/backends/"
for size in 16 32 48 128 256; do
  # One picture under both frameworks' names
  for name in ogura fcitx-ogura; do
    install -D -m 644 "$source/packaging/icons/fcitx-ogura-$size.png" "$root/usr/share/icons/hicolor/${size}x$size/apps/$name.png"
  done
done
package ogura-server "$(needs "$root/usr/libexec/ogura/ogura-server" "$root"/usr/lib/ogura/*.so "$root"/usr/lib/ogura/backends/libggml-cpu*.so), ogura-models (>= $version)" \
"Recommends: ibus-ogura | fcitx5-ogura
Suggests: libvulkan1, mesa-vulkan-drivers
Breaks: fcitx5-ogura (<< $full)
Replaces: fcitx5-ogura (<< $full)
Description: conversion server of the Japanese input method Ogura
 Ogura converts kana to kanji with language models that run on this computer,
 and keeps English words typed in the middle of Japanese as they are. This
 package is what its input methods for IBus and fcitx5 share."

cmake -S "$source/ibus" -B "$stage/ibus" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr
cmake --build "$stage/ibus"
DESTDIR=$stage/ibus-ogura cmake --install "$stage/ibus" --strip
package ibus-ogura "$(needs "$stage/ibus-ogura/usr/libexec/ogura/ibus-engine-ogura"), ibus (>= 1.5.21), ogura-server (= $full)" \
"Description: Japanese input method Ogura for IBus
 Ogura converts kana to kanji with language models that run on this computer,
 and keeps English words typed in the middle of Japanese as they are. This
 package is for IBus, which Ubuntu's desktop uses."

cmake -S "$source/fcitx5" -B "$stage/fcitx5" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DCMAKE_INSTALL_PREFIX=/usr
cmake --build "$stage/fcitx5"
DESTDIR=$stage/fcitx5-ogura cmake --install "$stage/fcitx5" --strip
package fcitx5-ogura "$(needs "$stage/fcitx5-ogura/usr/lib/$multiarch/fcitx5/libogura.so"), fcitx5 (>= 5.1), ogura-server (= $full)" \
"Recommends: fcitx5-config-qt
Description: Japanese input method Ogura for fcitx5
 Ogura converts kana to kanji with language models that run on this computer,
 and keeps English words typed in the middle of Japanese as they are. This
 package is for fcitx5."
