#!/usr/bin/env bash
# run_xvfb.sh <mode> <scenario file>. A scenario calls shot <name>, press <x> <y> and window.
set -euo pipefail

mode="${1:-debug}"
scenario="$2"
bundle="/out/bundle-$mode"

export DISPLAY=:99
Xvfb :99 -screen 0 1600x1000x24 >/tmp/xvfb.log 2>&1 &
for _ in $(seq 50); do xdotool getdisplaygeometry >/dev/null 2>&1 && break; sleep 0.1; done

eval "$(dbus-launch --sh-syntax)"
# libsecret wants an unlocked collection, which a login would otherwise give.
printf '' | gnome-keyring-daemon --unlock --components=secrets >/dev/null
openbox >/tmp/openbox.log 2>&1 &

mkdir -p /out/shots
export LIBGL_ALWAYS_SOFTWARE=1
"$bundle/verqis_client" >/out/shots/app.log 2>&1 &
app=$!

window() { xdotool search --sync --onlyvisible --name '^Verqis$' | head -1; }

shot() {
  import -window root "/out/shots/$1.png"
  echo "shot $1"
}

press() {
  local id
  id="$(window)"
  xdotool mousemove --window "$id" "$1" "$2" click 1
}

sleep 8
# shellcheck disable=SC1090
source "$scenario"

kill "$app" 2>/dev/null || true
wait "$app" 2>/dev/null || true
