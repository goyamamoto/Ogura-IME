#!/bin/bash
# The mean time of a key by the number of llama.cpp's threads, two runs each.
# Usage: time_threads.sh <folder of builds> <models folder> <keys> [<options of ogura-cli>...]
here=$(cd "$(dirname "$0")" && pwd)
echo "other load: $(uptime | grep -o 'load average.*'); waiting: ${OMP_WAIT_POLICY:-as the library does}"
for threads in 1 2 3 4 5 6; do
  line=
  for _ in 1 2; do
    line+=" $(OGURA_THREADS=$threads bash "$here/time_keys.sh" "$@" | grep -o '^mean [0-9]* ms, most [0-9]*' | tr -d ',')"
  done
  echo "at most $threads threads:$line"
done
