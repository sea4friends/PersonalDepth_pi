#!/usr/bin/env bash
# content.sh <folder with one folder per build artifact> <output folder>
# Checks the content of every package of the build run, also of those that no job can load.
# Writes content.tsv: artifact, file, sha256, tuple, arch, ok|BAD. Exit 1: a package is missing or wrong.
set -uo pipefail
in=${1:?usage: content.sh <artifacts folder> <output folder>} out=${2:?}
mkdir -p "$out"
: >"$out/content.tsv"
: >"$out/content.txt"
failed=0
say() { echo "$*" | tee -a "$out/content.txt"; }
# artifact name, expected target:target-version
expected='debian-x86_64-0 debian-x86_64:12
debian-x86_64-1 debian-x86_64:13
debian-arm64-2 debian-arm64:12
debian-arm64-3 debian-arm64:13
debian-armhf-4 debian-armhf:12
debian-armhf-5 debian-armhf:13
ubuntu-x86_64-6 ubuntu-x86_64:24.04
ubuntu-arm64-7 ubuntu-arm64:24.04
ubuntu-x86_64-8 ubuntu-x86_64:26.04
ubuntu-arm64-9 ubuntu-arm64:26.04
flatpak-x86_64 flatpak-x86_64:25.08
flatpak-aarch64 flatpak-aarch64:25.08
msvc-wx32 msvc-wx32:10'
while read -r name tuple; do
  say "== $name"
  f=("$in/$name"/*.tar.gz)
  if [[ ${#f[@]} != 1 || ! -f ${f[0]} ]]; then
    say "BAD: not exactly one package"
    printf '%s\t-\t-\t%s\t-\tBAD\n' "$name" "$tuple" >>"$out/content.tsv"
    failed=1
    continue
  fi
  pkg=${f[0]} ok=ok d=$(mktemp -d)
  sum=$(sha256sum "$pkg" | cut -d' ' -f1)
  say "$(basename "$pkg") $sum"
  tar -xzf "$pkg" -C "$d" || ok=BAD
  say "$(cd "$d" && find . -type f | sort | sed 's:^\./[^/]*/::')"
  xml=$(cat "$d"/*/metadata.xml 2>/dev/null)
  tag() { sed -n "s:.*<$1>\(.*\)</$1>.*:\1:p" <<<"$xml" | head -1; }
  got="$(tag target):$(tag target-version)" arch=$(tag target-arch)
  [[ $got == "$tuple" ]] || { say "BAD: tuple $got, expected $tuple"; ok=BAD; }
  if [[ $name == msvc-* ]]; then
    lib=$(find "$d" -name '*.dll' | head -1)
    if [[ -n $lib ]]; then
      desc=$(file -b "$lib")
      say "$desc"
      [[ $desc == PE32\ * ]] || { say "BAD: not a 32-bit DLL"; ok=BAD; }
    else
      say "BAD: no DLL"
      ok=BAD
    fi
  else
    lib=$(find "$d" -name libPersonalDepth_pi.so | head -1)
    case $name in
      *x86_64*) machine='X86-64' ;;
      *arm64* | *aarch64*) machine='AArch64' ;;
      *) machine='ARM$' ;;
    esac
    if [[ -n $lib ]]; then
      head_=$(readelf -h "$lib" | grep -E 'Class:|Machine:')
      dyn=$(readelf -d "$lib")
      say "$head_"
      say "$(grep -E '\((NEEDED|RPATH|RUNPATH)\)' <<<"$dyn" | sed 's/^ *0x[0-9a-f]* *//')"
      grep -qE "Machine:.*$machine" <<<"$head_" || { say "BAD: wrong machine"; ok=BAD; }
      ! grep -qE '\((RPATH|RUNPATH)\)' <<<"$dyn" || { say "BAD: RPATH or RUNPATH"; ok=BAD; }
    else
      say "BAD: no library"
      ok=BAD
    fi
  fi
  rm -rf "$d"
  [[ $ok == ok ]] || failed=1
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$(basename "$pkg")" "$sum" "$got" "$arch" "$ok" >>"$out/content.tsv"
done <<<"$expected"
# anything in the run that this list does not know
for dir in "$in"/*/; do
  n=$(basename "$dir")
  grep -q "^$n " <<<"$expected" || say "NOTE: artifact not in the list: $n"
done
exit "$failed"
