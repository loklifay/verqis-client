#!/usr/bin/env bash
# cross.sh <arch>: the service and the console, built in the x64 image without emulation.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
. "$here/natives.sh"
arch="${1:?which architecture: arm64}"
trap '[ -f /out/ready ] || touch /out/failed' EXIT

copy_sources
step "the packages"
(cd "$client" && flutter pub get --enforce-lockfile)
step "the service"
build_service "$arch" /out/verqis-service
step "the console"
build_console "$arch" /out/verqis
step "zstd for the emulated image"
mkdir -p /out/zstd
cp -L "$(command -v zstd)" $(ldd "$(command -v zstd)" | grep -o '/[^ ]*') /out/zstd/
touch /out/ready
step "done"
