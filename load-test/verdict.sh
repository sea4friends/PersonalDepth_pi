#!/usr/bin/env bash
# verdict.sh <output folder of gui.sh> - writes summary.txt. Exit 0: pass; 1: fail.
# The verdict does not rest on exit codes of OpenCPN. A data run passes only if its log has the line that
# the plugin's Init produces AND the chart area differs from the control picture in at least MIN percent.
# shellcheck disable=SC2329  # imported, loaded and drew are called through yes_no
set -uo pipefail
out=${1:?usage: verdict.sh <output folder>}
MIN=20
init='using data dir: .*PersonalDepth_pi'
failed=0
say() { echo "$*" | tee -a "$out/summary.txt"; }
bad() { say "FAIL: $*"; failed=1; }

# percent of pixels of two chart pictures that differ (whole number), empty if not comparable
differ() {
  local a=$out/$1/chart.png b=$out/$2/chart.png sa sb
  [[ -f $a && -f $b ]] || return 0
  sa=$(identify -format '%wx%h' "$a") sb=$(identify -format '%wx%h' "$b")
  [[ -n $sa && $sa == "$sb" ]] || return 0
  convert "$a" "$b" -compose difference -composite -alpha off -separate -evaluate-sequence max -threshold 0 \
    -format '%[fx:floor(mean*100)]' info: 2>/dev/null
}

: >"$out/summary.txt"
[[ ! -f $out/versions.txt ]] || say "$(head -4 "$out/versions.txt")"
say "print-abi: $(tail -1 "$out/print-abi.txt" 2>/dev/null)"
for r in noplugin ours draw-smooth1 draw-smooth0; do
  d=$out/$r
  say "== $r"
  [[ ! -f $d/import.txt ]] || say "$(grep -E '^(import-plugin|library installed)|Incompatible' "$d/import.txt")"
  [[ ! -f $d/run.txt ]] || say "$(paste -sd' ' "$d/run.txt")"
  [[ -f $d/opencpn.log ]] || { bad "$r: no opencpn.log"; continue; }
  say "$(grep -E "OpenCPN version|PluginLoader: Loading PlugIn: .*PersonalDepth|Cannot load library|Incompatible plugin|$init|PersonalDepth_pi perf:" "$d/opencpn.log" | head -6 | sed 's/^[0-9:.]* *//')"
  grep -qx 'alive_at_screenshot=yes' "$d/run.txt" 2>/dev/null || bad "$r: OpenCPN was not running at the screenshot"
  if [[ $r == noplugin ]]; then
    ! grep -q "$init" "$d/opencpn.log" || bad "$r: the control log has the Init line"
  else
    if grep -q "$init" "$d/opencpn.log"; then say "INIT RAN: yes"; else bad "$r: no Init line in the log"; fi
  fi
done

say "== chart area, percent of pixels that differ (a data run needs at least $MIN against control and against no data)"
# a control picture that is black is an empty desktop, not a chart
mean=$(identify -format '%[fx:floor(mean*100)]' "$out/noplugin/chart.png" 2>/dev/null)
if [[ -z $mean ]] || ((mean <= 10)); then bad "the control chart area is missing or black"; fi
say "control vs plugin without data: $(differ noplugin ours)"
for r in draw-smooth1 draw-smooth0; do
  for ref in noplugin ours; do
    n=$(differ "$ref" "$r")
    say "$ref vs $r: ${n:-not comparable}"
    if [[ -z $n ]] || ((n < MIN)); then bad "$r: the chart area equals the picture of $ref"; fi
  done
done
n=$(differ draw-smooth1 draw-smooth0)
say "draw-smooth1 vs draw-smooth0: ${n:-not comparable}"
[[ $n != 0 ]] || say "NOTE: Smooth=1 and Smooth=0 give the same picture (within 1 percent); compare the two screenshots"

# one line for the table of the summary job
yes_no() { if "$@"; then echo yes; else echo no; fi; }
imported() { grep -q '^import-plugin .* exit 0$' "$out/ours/import.txt" 2>/dev/null && grep -qx 'library installed: yes' "$out/ours/import.txt"; }
loaded() { grep -q "$init" "$out/ours/opencpn.log" 2>/dev/null; }
drew() {
  local r ref n
  for r in draw-smooth1 draw-smooth0; do
    grep -q "$init" "$out/$r/opencpn.log" 2>/dev/null || return 1
    for ref in noplugin ours; do
      n=$(differ "$ref" "$r")
      if [[ -z $n ]] || ((n < MIN)); then return 1; fi
    done
  done
}
ver=$(grep -ho 'OpenCPN version [0-9][^ ]*' "$out/noplugin/opencpn.log" 2>/dev/null | head -1)
if ((failed)); then verdict=FAIL; else verdict=PASS; fi
[[ ! -f $out/package.tsv ]] ||
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${PD_ID:-unnamed}" "$(cut -f1 "$out/package.tsv")" "${ver#OpenCPN version }" \
    "$(yes_no imported)" "$(yes_no loaded)" "$(yes_no drew)" "$verdict" >"$out/result.tsv"

if ((failed)); then say "RESULT: FAIL"; else say "RESULT: PASS"; fi
exit "$failed"
