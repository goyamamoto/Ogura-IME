#!/bin/bash
# The mean time of a key by the number of processors the server keeps to and how llama.cpp's threads wait, three runs each.
# Usage: time_matrix.sh <folder of builds> <models folder> <keys> [<options of ogura-cli>...]
here=$(cd "$(dirname "$0")" && pwd)
echo "other load: $(uptime | grep -o 'load average.*')"
for wait in active passive; do
  for processors in 2 3 4 5 6 8; do
    line=
    for _ in 1 2 3; do
      line+=" $(OMP_WAIT_POLICY=$wait OGURA_PROCESSORS=$processors bash "$here/time_keys.sh" "$@" | grep -o '^mean [0-9]* ms, most [0-9]*' | tr -d ',')"
    done
    echo "$wait, $processors processors:$line"
  done
done
