#!/usr/bin/env bash
# flatpak.sh <package folder> <output folder> - on a disposable GitHub runner: OpenCPN from Flathub,
# then gui.sh and verdict.sh.
set -euo pipefail
in=${1:?usage: flatpak.sh <package folder> <output folder>} out=${2:?}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
app=org.opencpn.OpenCPN
[[ ${GITHUB_ACTIONS:-} == true ]] || { echo "flatpak.sh: only on a GitHub runner" >&2; exit 1; }
mkdir -p "$out"
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -q
sudo apt-get install -y -q flatpak dbus xvfb xauth xdotool imagemagick openbox wmctrl mesa-utils
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install --user -y --noninteractive flathub "$app"
{
  uname -m
  LC_ALL=C flatpak info --user "$app" | grep -E '^ *(Version|Commit|Runtime):'
} >"$out/versions.txt"
XDG_RUNTIME_DIR=$(mktemp -d)
export XDG_RUNTIME_DIR
dbus-run-session -- bash "$here/gui.sh" flatpak "$in" "$out"
