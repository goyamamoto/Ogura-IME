#!/bin/zsh
# Makes the package's icons from the Mac app's (macOS only, with sips).
# Usage: make_icons.sh
here=${0:A:h}
app=$here/../../Ogura/Assets.xcassets/AppIcon.appiconset
for size in 16 32 48 128 256; do
  sips -z $size $size $app/512.png --out $here/icons/fcitx-ogura-$size.png
done
