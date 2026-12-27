#!/usr/bin/env bash
# summary.sh <content.tsv> <folder with the results of the load jobs> - prints one table (Markdown).
set -uo pipefail
content=${1:?usage: summary.sh <content.tsv> <results folder>} res=${2:?}
# load job, build artifact it takes
jobs='check-ubuntu-24.04-x86_64 ubuntu-x86_64-6
ubuntu-26.04-x86_64 ubuntu-x86_64-8
debian-13-x86_64 debian-x86_64-1
debian-12-x86_64-on-ubuntu-24.04 debian-x86_64-0
flatpak-25.08-x86_64 flatpak-x86_64
ubuntu-24.04-arm64 ubuntu-arm64-7
ubuntu-26.04-arm64 ubuntu-arm64-9
debian-13-arm64 debian-arm64-3
debian-12-arm64-on-ubuntu-24.04 debian-arm64-2
debian-13-armhf debian-armhf-5
flatpak-25.08-aarch64 flatpak-aarch64'
all=$(find "$res" -name result.tsv -exec cat {} + 2>/dev/null)
row() { printf '| %s | %s | %s | %s | %s | %s | %s | %s | %s |\n' "$@"; }
row package sha256 tuple 'load job' OpenCPN imported loaded drew result
row --- --- --- --- --- --- --- --- ---
while IFS=$'\t' read -r name file sum tuple arch ok; do
  [[ $file != - ]] || file="$name (missing)"
  found=0
  while read -r job art; do
    [[ $art == "$name" ]] || continue
    found=1
    line=$(awk -F'\t' -v j="$job" -v s="$sum" '$1 == j && $2 == s' <<<"$all" | head -1)
    if [[ -n $line ]]; then
      IFS=$'\t' read -r _ _ ver imp loa dre verdict <<<"$line"
      row "$file" "$sum" "$tuple $arch" "$job" "${ver:--}" "$imp" "$loa" "$dre" "$verdict"
    else
      row "$file" "$sum" "$tuple $arch" "$job" - - - - 'NO RESULT'
    fi
  done <<<"$jobs"
  ((found)) || row "$file" "$sum" "$tuple $arch" - - 'not run' 'not run' 'not run' "content $ok"
done <"$content"
row 'macOS universal (darwin-wx32)' - - - - 'not run' 'not run' 'not run' 'no package in the build run'
