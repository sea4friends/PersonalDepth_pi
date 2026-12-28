#!/usr/bin/env bash
# mac.sh <folder with packages in subfolders> <output folder> - only for a disposable macOS runner.
# For each package: missing-symbol check, import with opencpn-cmd, real OpenCPN runs with an own profile. It records; it does not judge.
# bash 3.2 (the one of macOS).
set -uo pipefail
in=${1:?} out=${2:?}
here=$(cd "$(dirname "$0")" && pwd)
[[ ${GITHUB_ACTIONS:-} == true ]] || { echo "not a GitHub runner" >&2; exit 1; }
app=/Applications/OpenCPN.app/Contents
lib=libPersonalDepth_pi.dylib
SETTLE=${PD_SETTLE:-35}
mkdir -p "$out"
work=$(mktemp -d)
swiftc -O -o "$work/windows" "$here/windows.swift" || echo "windows.swift does not compile"

limit() { # limit <seconds> <command...>
  local s=$1; shift
  perl -e 'alarm shift; exec @ARGV or exit 127' "$s" "$@"
}

archs="arm64"
if /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; then archs="arm64 x86_64"; fi
{
  sw_vers; uname -m; echo "architectures that run here: $archs"
  /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Info.plist"
  codesign -dv "$app/MacOS/OpenCPN" 2>&1 | grep -E 'flags|Signature|TeamIdentifier'
  codesign -d --entitlements - "$app/MacOS/OpenCPN" 2>&1
  system_profiler SPDisplaysDataType
} >"$out/machine.txt" 2>&1

# ---- symbols the plugin takes from wxWidgets or from the host, that neither the app nor its libraries export
for a in arm64 x86_64; do
  for f in "$app/MacOS/OpenCPN" "$app"/Frameworks/*.dylib; do nm -arch $a -gUj "$f" 2>/dev/null; done | sort -u >"$work/exports.$a"
  echo "$a: $(wc -l <"$work/exports.$a") exported symbols" >>"$out/machine.txt"
done
symbols() { # symbols <dylib>
  local a
  for a in arm64 x86_64; do
    nm -arch $a -um "$1" | grep -E 'from libwx|dynamically looked up' >"$work/und"
    echo "== $a: $(wc -l <"$work/und" | tr -d ' ') symbols from wxWidgets or the host; missing:"
    sed -E 's/.*external ([^ ]+) .*/\1/' "$work/und" | sort -u | comm -23 - "$work/exports.$a" | c++filt
  done
}

# run <output folder> <arch> <package or -> <data: none|0|1 = Smooth> <OpenGL 0|1>
run() {
  local d=$1 a=$2 pkg=$3 smooth=$4 gl=$5 h i pid w rc=0 alive=no signal=none conf logf
  mkdir -p "$d"
  h=$(mktemp -d "$work/home.XXXXXX")
  conf="$h/Library/Preferences/opencpn"
  mkdir -p "$conf" "$h/Library/Logs" "$h/Library/Application Support/OpenCPN/Contents"
  # CFFIXED_USER_HOME: the home folder as the system libraries see it
  local e="env HOME=$h CFFIXED_USER_HOME=$h LANG=en_US.UTF-8"
  if [[ $pkg != - ]]; then
    limit 300 /usr/bin/arch -$a $e "$app/MacOS/opencpn-cmd" import-plugin "$pkg" >"$d/import.txt" 2>&1 </dev/null || rc=$?
    echo "import-plugin $(basename "$pkg") exit $rc" >>"$d/import.txt"
    (cd "$h" && find . -name "$lib") >>"$d/import.txt"
    local so
    so=$(find "$h" -name "$lib" | head -1)
    if [[ -n $so ]]; then
      rc=0
      limit 120 /usr/bin/arch -$a $e "$app/MacOS/opencpn-cmd" -v load-plugin "$so" >"$d/cmd-load.txt" 2>&1 </dev/null || rc=$?
      echo "load-plugin exit $rc" >>"$d/cmd-load.txt"
      rm -f "$h"/Library/Logs/opencpn.log
    fi
  fi
  {
    printf '[Settings]\nOpenGL=%s\nNavMessageShown=1\nShowStatusBar=1\n' "$gl"
    printf 'ConfigVersionString=Version 5.14.2-universal+bd6986a08 Build 2026-09-24\n'
    printf '[Settings/GlobalState]\nVPLatLon=" 43.3000, 5.3000"\nVPScale=1.5\nOwnShipLatLon=" 43.3000, 5.2960"\nbFollow=0\n'
    if [[ $pkg != - ]]; then
      printf '[PlugIns/%s]\nbEnabled=1\n' "$lib"
      if [[ $smooth != none ]]; then
        mkdir -p "$h/pd-db"
        tar -xf "$here/data/pd-db.tar" -C "$h/pd-db"
        printf '[PlugIns/PersonalDepth]\nDbFolder=%s\nSmooth=%s\nPerfLog=1\n' "$h/pd-db" "$smooth"
      fi
    fi
  } >"$conf/opencpn.ini"
  /usr/bin/arch -$a $e "$app/MacOS/OpenCPN" >"$d/stdout.txt" 2>&1 </dev/null &
  pid=$!
  # wait for a window of our process, then let it draw
  for ((i = 0; i < 90; i++)); do
    "$work/windows" | awk -v p=$pid '$2 == p && $6 > 300 { f = 1 } END { exit !f }' && break
    kill -0 $pid 2>/dev/null || break
    sleep 1
  done
  sleep "$SETTLE"
  kill -0 $pid 2>/dev/null && alive=yes
  "$work/windows" >"$d/windows.txt" 2>&1
  limit 30 screencapture -x "$d/screen.png" >"$d/screencapture.txt" 2>&1 || echo "screencapture (screen) exit $?" >>"$d/screencapture.txt"
  for w in $(awk -v p=$pid '$2 == p && $6 > 100 {print $1}' "$d/windows.txt" | head -4); do
    limit 30 screencapture -x -o -l "$w" "$d/window-$w.png" >>"$d/screencapture.txt" 2>&1 || echo "screencapture (window $w) exit $?" >>"$d/screencapture.txt"
  done
  if kill -0 $pid 2>/dev/null; then
    limit 10 osascript -e "tell application \"System Events\" to get name of every window of (first process whose unix id is $pid)" >"$d/ax-windows.txt" 2>&1
    signal=TERM; kill -TERM $pid 2>/dev/null
    for ((i = 0; i < 15; i++)); do kill -0 $pid 2>/dev/null || break; sleep 1; done
    if kill -0 $pid 2>/dev/null; then signal=KILL; kill -KILL $pid 2>/dev/null; fi
  fi
  rc=0; wait $pid 2>/dev/null || rc=$?
  logf="$h/Library/Logs/opencpn.log"
  if [[ -f $logf ]]; then cp "$logf" "$d/opencpn.log"; else
    echo "no log in the own profile" >>"$d/run.txt"
    (cd "$h" && find . -type f | head -50) >>"$d/run.txt"
    cp "$HOME/Library/Logs/opencpn.log" "$d/opencpn-real-home.log" 2>/dev/null
  fi
  cp "$conf/opencpn.ini" "$d/opencpn.ini.after" 2>/dev/null
  {
    echo "arch=$a data=$smooth opengl=$gl alive_at_screenshot=$alive signal=$signal exit=$rc"
    if grep -q 'using data dir: .*PersonalDepth_pi' "$d/opencpn.log" 2>/dev/null; then echo "INIT RAN: yes"; else echo "INIT RAN: no"; fi
  } >>"$d/run.txt"
  echo "--- ${d#"$out"/}"
  cat "$d/run.txt"
  [[ ! -f $d/import.txt ]] || cat "$d/import.txt" "$d/cmd-load.txt"
  grep -iE 'using data dir|Cannot load|dlopen|symbol not found|Failed to load|Incompatible|Renderer String|perf:' "$d/opencpn.log" | cut -c1-900 | head -12
}

for a in $archs; do run "$out/control/$a" "$a" - none 1; done
for p in "$in"/*/; do
  name=$(basename "$p")
  pkg=$(ls "$p"PersonalDepth-*.tar.gz)
  o=$out/$name
  mkdir -p "$o" "$work/$name"
  shasum -a 256 "$pkg" | sed 's: /.*/: :' >"$o/package.txt"
  tar -xzf "$pkg" -C "$work/$name"
  symbols "$(find "$work/$name" -name $lib)" >"$o/missing-symbols.txt" 2>&1
  echo "=== $name"; cat "$o/package.txt" "$o/missing-symbols.txt"
  for a in $archs; do run "$o/$a-data" "$a" "$pkg" 1 1; done
  run "$o/arm64-nodata" arm64 "$pkg" none 1
  case $name in cand-*) run "$o/arm64-data-smooth0" arm64 "$pkg" 0 1 ;; esac
done
mkdir -p "$out/crash"
cp "$HOME"/Library/Logs/DiagnosticReports/OpenCPN* "$HOME"/Library/Logs/DiagnosticReports/opencpn* "$out/crash/" 2>/dev/null
exit 0
