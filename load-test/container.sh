#!/usr/bin/env bash
# container.sh <ppa|backports> - root, inside a throw-away container. Installs OpenCPN and the test tools,
# then runs gui.sh and verdict.sh as an ordinary user.
# Mounts: /lt (these scripts, read only), /in (the one package, read only), /out (results).
set -euo pipefail
source_name=${1:?usage: container.sh <ppa|backports>}
export DEBIAN_FRONTEND=noninteractive
apt_update() { apt-get -o APT::Update::Error-Mode=any -o Acquire::Retries=3 update -q; }
apt_get() { apt-get -o Acquire::Retries=3 install -y -q "$@"; }
trap 'chmod -R a+rX /out' EXIT

apt_update
case $source_name in
  ppa)
    apt_get software-properties-common
    add-apt-repository -y -n ppa:opencpn/opencpn
    apt_update
    apt_get opencpn
    ;;
  backports)
    # shellcheck disable=SC1091
    . /etc/os-release
    echo "deb http://deb.debian.org/debian $VERSION_CODENAME-backports main" >/etc/apt/sources.list.d/backports.list
    apt_update
    apt_get -t "$VERSION_CODENAME-backports" opencpn
    ;;
  *) echo "unknown source $source_name" >&2; exit 2 ;;
esac
{
  dpkg-query -W -f='${Package}=${Version}\n' opencpn
  echo "architecture=$(dpkg --print-architecture)"
  grep -E '^(ID|VERSION_ID)=' /etc/os-release
  LC_ALL=C apt-cache policy opencpn
} >/out/versions.txt

# ldd before the test tools arrive: what they bring must not hide a missing library
mkdir -p /tmp/unpack
tar -xzf /in/*.tar.gz -C /tmp/unpack
ldd "$(find /tmp/unpack -name libPersonalDepth_pi.so)" >/out/ldd.txt 2>&1 || true

apt_get xvfb xauth xdotool imagemagick openbox wmctrl mesa-utils libgl1-mesa-dri fonts-dejavu-core

useradd --create-home tester

# Ubuntu 26.04 decodes images with glycin, in a bwrap sandbox, as on a desktop. Without the sandbox glycin writes
# a warning to file descriptor 2; OpenCPN started without a terminal has its X connection there and exits.
# So the sandbox must work in this container (see the workflow).
if dpkg-query -W glycin-loaders >/dev/null 2>&1; then
  if ! runuser -u tester -- bwrap --unshare-all --die-with-parent --ro-bind / / --dev /dev true; then
    echo "container: bwrap cannot make its sandbox here" >&2
    exit 1
  fi
  echo "image loader sandbox: works" >>/out/versions.txt
fi
chown -R tester /out
runuser -u tester -- env HOME=/home/tester LANG=C.UTF-8 LC_ALL=C.UTF-8 bash /lt/gui.sh native /in /out
