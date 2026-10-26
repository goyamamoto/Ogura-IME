#!/bin/bash
# The time of a key with several models, taken in turn three times so that a slow moment does not fall on one of them.
# Usage: time_models.sh <folder of builds> <keys> <models folder>...      (see time_keys.sh)
here=$(cd "$(dirname "$0")" && pwd)
work=$1
keys=$2
shift 2
for round in 1 2 3; do
  for models in "$@"; do
    echo "$round $(basename "$models"): $(bash "$here/time_keys.sh" "$work" "$models" "$keys" | tail -n 1)"
  done
done
