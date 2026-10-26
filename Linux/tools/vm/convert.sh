#!/bin/bash
# What the build in the VM converts keys to (each key waits for its conversion, then a pause, then Enter).
# Usage: convert.sh <models folder> <options of ogura-cli, "" for none> <keys>...
work=$HOME/ogura
export OGURA_RESOURCES=$1 OGURA_BACKENDS=$work/llama/backends
options=$2
shift 2
"$work/server-zenzai/release/ogura-cli" --cpu --wait $options type "$@" 2> /dev/null | grep -v 'data is not set'
