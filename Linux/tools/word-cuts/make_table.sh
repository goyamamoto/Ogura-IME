#!/bin/bash
# Makes the shipped table resources/WordCuts/phrases.tsv (word, reading, cuts) from the dictionaries: the phrase entries
# that the dictionary's own words cut (cut_by_dictionary.py; what macOS cuts, compare_cutters.swift, is only compared with).
# Stops when the out folder is there already.
#
# Usage: make_table.sh <Dictionary folder of the converter> <supplement folder> <out folder, new>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dictionary=$1 supplement=$2 out=$3
if [[ -e $out ]]; then
  echo "$out is there already: name a new folder"
  exit 1
fi
mkdir -p "$out"
python3 -I "$here/phrase_entries.py" "$dictionary" "$supplement" > "$out/entries.tsv"
awk -F'\t' -v OFS='\t' '{print $1, $2, $5, "", ""}' "$out/entries.tsv" > "$out/uncut.tsv"
python3 -I "$here/cut_by_dictionary.py" "$out/uncut.tsv" "$dictionary" "$supplement" > "$out/cut.tsv"
awk -F'\t' -v OFS='\t' '$6 != "-" && $6 != "" {print $1, $2, $6}' "$out/cut.tsv" > "$out/phrases.tsv"
