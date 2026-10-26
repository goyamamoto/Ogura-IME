#!/bin/bash
# How long each key's conversion takes on this machine (every key waits for its own conversion), in milliseconds.
# Usage: time_keys.sh <folder of builds> <models folder> <keys> [<options of ogura-cli>...]
# OGURA_THREADS=<n> runs the models with at most n threads. To be run while the computer does nothing else: what else runs
# takes the processors the threads need, and the times say nothing
work=$1
export OGURA_RESOURCES=$2 OGURA_BACKENDS=$work/llama/backends
keys=$3
shift 3
"$work/server-zenzai/release/ogura-cli" --cpu --wait "$@" times "$keys" 2> /dev/null | grep -v 'data is not set' \
  | awk -F'\t' '{ split($2, t, " "); ms = t[1] * (t[2] ~ /seconds/ ? 1000 : 1); if ($1 != "Enter") { n++; sum += ms; if (ms > most) most = ms; line = line sprintf("%d ", ms) } else { enter = ms; text = $3 } }
      END { printf "%s\nmean %.0f ms, most %.0f ms, Enter %.0f ms: %s\n", line, sum / n, most, enter, text }'
