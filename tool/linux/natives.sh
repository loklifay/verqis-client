work=/work
client="$work/verqis-client"
service="$work/verqis-service"

step() {
  echo "== $1"
  echo "   at $(date -u +%T)"
}

# A commit landing in a shared .git mid-copy fails the tar.
copy_client() {
  mkdir -p "$client"
  tar -C /src --exclude=./.git --exclude=./build --exclude=.dart_tool \
      --exclude=./coverage --exclude=./linux/flutter/ephemeral \
      --exclude=./windows/flutter/ephemeral --exclude=./android/.gradle \
      --exclude=./android/.kotlin --exclude=./android/build \
      --exclude=./android/libEngines/libengines.aar -cf - . |
    tar -C "$client" -xf -
}

copy_sources() {
  copy_client
  mkdir -p "$service"
  tar -C /service --exclude=./.git --exclude=./bin -cf - . |
    tar -C "$service" -xf -
  # `tool/build_release.dart` waits for this line.
  step "sources copied"
}

# build_service <GOARCH> <executable>
build_service() {
  local goarch="$1" executable="$2" core patched awg awgPatched
  core="$(sed -n 's/^[[:space:]]*github\.com\/xtls\/xray-core \(v[^[:space:]]*\).*/\1/p' "$service/go.mod")"
  patched="/src/build/libxray/xray-core-$core"
  if [ -z "$core" ] || [ ! -d "$patched" ]; then
    echo "No patched xray-core ${core:-?} in build/libxray: run dart run tool/build_service.dart once on the host." >&2
    return 1
  fi
  awg="$(sed -n 's/^[[:space:]]*github\.com\/amnezia-vpn\/amneziawg-go\/v3 \(v[^[:space:]]*\).*/\1/p' "$service/go.mod")"
  awgPatched="/src/build/awg-engine/amneziawg-go-$awg"
  if [ -z "$awg" ] || [ ! -f "$awgPatched/.patched-from" ]; then
    echo "No patched amneziawg-go ${awg:-?} in build/awg-engine: run dart run tool/build_service.dart once on the host." >&2
    return 1
  fi

  cp "$service/go.mod" "$work/service.mod"
  cp "$service/go.sum" "$work/service.sum"
  echo "replace github.com/xtls/xray-core => $patched" >> "$work/service.mod"
  echo "replace github.com/amnezia-vpn/amneziawg-go/v3 => $awgPatched" >> "$work/service.mod"
  # `dart run` would first compile the build hooks of every package.
  (
    cd "$client"
    dart tool/go_runtime_clock.dart --arch "$goarch" --into "$work/runtime-clock"
  )
  (
    cd "$service"
    go mod tidy -modfile="$work/service.mod"
    CGO_ENABLED=0 GOARCH="$goarch" GOFLAGS="-overlay=$work/runtime-clock/overlay.json" \
      go build -modfile="$work/service.mod" -trimpath -tags grpcnotrace \
      -ldflags "-s -w -X main.buildStamp=$(date -u +%Y%m%d-%H%M%S)" -o "$executable" ./cmd/verqis-service
  )
}

# build_console <x64|arm64> <executable>
build_console() {
  (cd "$client" && dart tool/compile_console.dart --output "$2" --arch "$1")
}
