#!/usr/bin/env bash
# `pub get` in a shared checkout would rewrite its package config, so the tree is copied.
set -euo pipefail

mode="${1:-debug}"
here="$(dirname "$0")"
. "$here/arch.sh"
. "$here/natives.sh"

copy_client
cd "$client"
flutter pub get --enforce-lockfile
flutter build linux "--$mode"
build_console "$flutter_arch" build/console/verqis

bundle="build/linux/$flutter_arch/$mode/bundle"
install -D -m 0755 build/console/verqis "$bundle/bin/verqis"
rm -rf "/out/bundle-$mode"
cp -a "$bundle" "/out/bundle-$mode"
echo "bundle: /out/bundle-$mode"
