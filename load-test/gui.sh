#!/usr/bin/env bash
# gui.sh <native|flatpak> <package folder> <output folder>
# Four OpenCPN runs on a virtual X display: control (no plugin), plugin without data, data with Smooth=1,
# data with Smooth=0. It records; verdict.sh judges. Exit 0: all runs were made.
# Only for a disposable machine: in flatpak mode it deletes the OpenCPN profile before each run.
# Waits in seconds, longer under emulation: PD_WELCOME (first window), PD_SETTLE (before the screenshot).
set -euo pipefail
mode=${1:?usage: gui.sh <native|flatpak> <package folder> <output folder>}
in=${2:?} out=${3:?}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WELCOME=${PD_WELCOME:-120} SETTLE=${PD_SETTLE:-40}
app=org.opencpn.OpenCPN
lib=libPersonalDepth_pi.so
# part of the 1280x800 screen that shows only chart: no toolbar, title, status bar or desktop
CROP=560x370+180+40
fail() { echo "gui: FAILED: $*" >&2; exit 1; }
[[ ${GITHUB_ACTIONS:-} == true || -e /.dockerenv || -e /run/.containerenv ]] || fail "not a disposable CI machine"

shopt -s nullglob
pkgs=("$in"/PersonalDepth-*.tar.gz)
[[ ${#pkgs[@]} == 1 ]] || fail "need exactly one package in $in, found ${#pkgs[@]}"
pkg=${pkgs[0]}
mkdir -p "$out"
tuple=$(tar -xzOf "$pkg" --wildcards '*/metadata.xml' | sed -n 's:.*<target>\(.*\)</target>.*:\1:p;s:.*<target-version>\(.*\)</target-version>.*:\1:p' | paste -sd:)
printf '%s\t%s\t%s\n' "$(sha256sum "$pkg" | cut -d' ' -f1)" "$(basename "$pkg")" "$tuple" >"$out/package.tsv"
work=$(mktemp -d)

cli() { # cli <home> <opencpn-cmd arguments...>
  local h=$1
  shift
  if [[ $mode == flatpak ]]; then
    timeout 600 flatpak run --user --command=opencpn-cmd "$app" "$@" </dev/null
  else
    HOME=$h timeout 600 opencpn-cmd "$@" </dev/null
  fi
}

export DISPLAY=:99
unset XDG_DATA_HOME XDG_CONFIG_HOME
Xvfb :99 -screen 0 1280x800x24 -nolisten tcp >"$out/xvfb.log" 2>&1 &
xpid=$!
sleep 5
openbox >"$out/openbox.log" 2>&1 &
wpid=$!
trap 'kill "$wpid" "$xpid" 2>/dev/null || true' EXIT   # our own two children only
sleep 3
{ kill -0 "$xpid" && kill -0 "$wpid"; } 2>/dev/null || fail "Xvfb or openbox did not start"
timeout 300 glxinfo -B >"$out/glxinfo.txt" 2>&1 || true

mkdir -p "$work/version-home"
cli "$work/version-home" print-abi >"$out/print-abi.txt" 2>&1 || echo "print-abi exit $?" >>"$out/print-abi.txt"

welcome() { timeout 60 xdotool search --onlyvisible --name '^Welcome to OpenCPN' 2>/dev/null | head -1; }
# the licence dialog: the place of the button in 5.14, else the lower right corner, else Return
accept() {
  local WIDTH=0 HEIGHT=0 g
  if (($2 % 3 == 1)); then timeout 60 xdotool mousemove --window "$1" 283 417 click 1 || true; return; fi
  if (($2 % 3 == 0)); then timeout 60 xdotool windowfocus "$1" key --clearmodifiers Return || true; return; fi
  g=$(timeout 60 xdotool getwindowgeometry --shell "$1" || true)
  [[ $g =~ WIDTH=([0-9]+) ]] && WIDTH=${BASH_REMATCH[1]}
  [[ $g =~ HEIGHT=([0-9]+) ]] && HEIGHT=${BASH_REMATCH[1]}
  ((WIDTH > 65 && HEIGHT > 28)) || return 0
  timeout 60 xdotool mousemove --window "$1" $((WIDTH - 65)) $((HEIGHT - 28)) click 1 || true
}
# the opencpn process below our own "flatpak run"
child_opencpn() {
  local todo=("$1") p
  local -a c
  while ((${#todo[@]})); do
    p=${todo[0]}
    todo=("${todo[@]:1}")
    [[ $(cat "/proc/$p/comm" 2>/dev/null) != opencpn ]] || { echo "$p"; return 0; }
    read -ra c <<<"$(cat /proc/"$p"/task/*/children 2>/dev/null </dev/null | tr '\n' ' ')"
    todo+=("${c[@]}")
  done
  return 1
}
stop() { # stop <signal> <our pid>
  local p=$2
  if [[ $mode == flatpak ]]; then p=$(child_opencpn "$2") || p=$2; fi
  kill "-$1" "$p" 2>/dev/null || true
}
gone() { # gone <pid> <seconds>
  local i
  for ((i = 0; i < $2; i++)); do kill -0 "$1" 2>/dev/null || return 0; sleep 1; done
  return 1
}

# run <name> <plugin 0|1> <data: none|0|1 = value of Smooth>
run() {
  local name=$1 plugin=$2 smooth=$3 d=$out/$1 h=$work/home-$1 data conf db="" w="" dialog=neither alive=no rc=0 signal=none i pid
  mkdir -p "$d" "$h"
  if [[ $mode == flatpak ]]; then
    data=$HOME/.var/app/$app
    rm -rf "${data:?}"
    conf=$data/config/opencpn
    mkdir -p "$data/pdin"
    cp "$pkg" "$data/pdin/"
  else
    data=$h
    conf=$h/.opencpn
  fi
  mkdir -p "$conf"
  if [[ $plugin == 1 ]]; then
    local src=$pkg
    [[ $mode != flatpak ]] || src=$data/pdin/$(basename "$pkg")
    rc=0
    cli "$h" import-plugin "$src" >"$d/import.txt" 2>&1 || rc=$?
    echo "import-plugin $(basename "$pkg") exit $rc" >>"$d/import.txt"
    if [[ -n $(find "$data" -name "$lib" -print -quit) ]]; then echo "library installed: yes"; else echo "library installed: no"; fi >>"$d/import.txt"
  fi
  if [[ $smooth != none ]]; then
    db=$data/pd-db
    mkdir -p "$db"
    tar -xf "$here/data/pd-db.tar" -C "$db"
  fi
  {
    printf '[Settings]\nOpenGL=1\nNavMessageShown=1\nShowStatusBar=1\n'
    printf '[Settings/GlobalState]\nVPLatLon=" 43.3000, 5.3000"\nVPScale=1.5\nOwnShipLatLon=" 43.3000, 5.2960"\nbFollow=0\n'
    if [[ $plugin == 1 ]]; then
      printf '[PlugIns/%s]\nbEnabled=1\n' "$lib"
      [[ -z $db ]] || printf '[PlugIns/PersonalDepth]\nDbFolder=%s\nSmooth=%s\nPerfLog=1\n' "$db" "$smooth"
    fi
  } >"$conf/opencpn.conf"
  if [[ $mode == flatpak ]]; then
    flatpak run --user "$app" >"$d/stdout.txt" 2>&1 </dev/null &
  else
    HOME=$h opencpn >"$d/stdout.txt" 2>&1 </dev/null &
  fi
  pid=$!
  for ((i = 0; i < WELCOME; i++)); do
    w=$(welcome || true)
    [[ -z $w ]] || break
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  if [[ -n $w ]]; then
    sleep 2
    dialog=stuck
    for ((i = 1; i <= 180; i++)); do
      ((i % 30 != 1)) || accept "$w" $((i / 30 + 1))
      sleep 1
      [[ -n $(welcome || true) ]] || { dialog=accepted; break; }
    done
  fi
  sleep "$SETTLE"
  # a failed picture is left for verdict.sh to report
  timeout 300 import -window root "$d/screen.png" || echo "$name: no screenshot"
  timeout 300 convert "$d/screen.png" -crop "$CROP" +repage "$d/chart.png" || true
  timeout 60 wmctrl -l >"$d/windows.txt" || true
  # the host name is not part of the evidence
  sed -i -E 's/^(0x[0-9a-f]+ +-?[0-9]+ +)[^ ]+ /\1- /' "$d/windows.txt"
  if kill -0 "$pid" 2>/dev/null; then alive=yes; fi
  timeout 60 wmctrl -c 'OpenCPN 5.' || true
  if ! gone "$pid" $((SETTLE * 2)); then
    signal=TERM
    stop TERM "$pid"
    if ! gone "$pid" 30; then
      signal=KILL
      stop KILL "$pid"
      gone "$pid" 10 || kill -KILL "$pid" 2>/dev/null || true
    fi
  fi
  rc=0
  wait "$pid" || rc=$?
  cp "$conf/opencpn.log" "$d/opencpn.log" 2>/dev/null || echo "$name: no opencpn.log"
  printf 'dialog=%s\nalive_at_screenshot=%s\nsignal=%s\nexit=%s\n' "$dialog" "$alive" "$signal" "$rc" >"$d/run.txt"
  echo "$name: dialog=$dialog alive=$alive signal=$signal exit=$rc"
}

run noplugin 0 none
run ours 1 none
run draw-smooth1 1 1
run draw-smooth0 1 0

tar -xzOf "$pkg" --wildcards '*/metadata.xml' >"$out/metadata.xml"
bash "$here/verdict.sh" "$out"
