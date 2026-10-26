#!/bin/bash
# Builds the server and the command line tool in the VM, with Zenzai.
export PATH=/opt/swift/usr/bin:$PATH OGURA_ZENZAI=1
cd "$(dirname "$0")/../../server"
# A checkout of the converter, when one is there
[[ -d ../converter/AzooKeyKanaKanjiConverter ]] && export OGURA_CONVERTER=$(cd ../converter/AzooKeyKanaKanjiConverter && pwd)
swift build -c release --scratch-path ~/ogura/server-zenzai -j 8 -Xlinker -L$HOME/ogura/llama/lib -Xlinker -rpath -Xlinker $HOME/ogura/llama/lib 2>&1 \
  | sed "s/\x1b\[[0-9;]*m//g" | grep -E "error:|Build complete" | cut -c1-220
