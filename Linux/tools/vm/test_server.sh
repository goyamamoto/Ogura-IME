#!/bin/bash
# Runs the server's own tests in the VM (without language models).
export PATH=/opt/swift/usr/bin:$PATH OGURA_ZENZAI=1
cd "$(dirname "$0")/../../server"
[[ -d ../converter/AzooKeyKanaKanjiConverter ]] && export OGURA_CONVERTER=$(cd ../converter/AzooKeyKanaKanjiConverter && pwd)
swift test --scratch-path ~/ogura/server-tests -j 4 -Xlinker -L$HOME/ogura/llama/lib -Xlinker -rpath -Xlinker $HOME/ogura/llama/lib "$@" 2>&1 \
  | sed "s/\x1b\[[0-9;]*m//g" | grep -E "error:|✘|Test run|Build complete|Fatal|recorded an issue" | cut -c1-220
