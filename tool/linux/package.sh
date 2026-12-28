#!/usr/bin/env bash
set -euo pipefail

stage=/work/stage
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/arch.sh"
. "$here/natives.sh"
. "$here/depends.sh"
natives="${VERQIS_NATIVES:-}"
packages="$work/packages"

copy_sources

full="$(sed -n 's/^version: *//p' "$client/pubspec.yaml")"
version="${full%%+*}"
release="${full#*+}"

step "the packages"
(cd "$client" && flutter pub get --enforce-lockfile)

if [ -z "$natives" ]; then
  step "the service"
  build_service "$(go env GOARCH)" "$work/bin/verqis-service"
fi

step "the client"
(
  cd "$client"
  flutter build linux --release --obfuscate --split-debug-info=/out/symbols \
    ${VERQIS_UPDATE_REPO:+--dart-define=VERQIS_UPDATE_REPO=$VERQIS_UPDATE_REPO} \
    ${VERQIS_GATEWAY_DEFINES:+--dart-define-from-file=$VERQIS_GATEWAY_DEFINES}
)
bundle="$client/build/linux/$flutter_arch/release/bundle"

step "the native symbols"
# Before the console goes in: a strip cuts the snapshot appended to it.
mkdir -p /out/symbols/native
while IFS= read -r -d '' elf; do
  llvm-readelf -S "$elf" 2>/dev/null | grep -q ' \.symtab ' || continue
  symbols="/out/symbols/native/$(basename "$elf").debug"
  llvm-objcopy --only-keep-debug "$elf" "$symbols"
  llvm-strip --strip-unneeded "$elf"
  llvm-objcopy --add-gnu-debuglink="$symbols" "$elf"
done < <(find "$bundle" -type f \( -name '*.so' -o -perm -u+x \) -print0)

if [ -n "$natives" ]; then
  step "the service and the console from cross.sh"
  until [ -f "$natives/ready" ]; do
    if [ -f "$natives/failed" ]; then
      echo "cross.sh failed: no service and no console to package." >&2
      exit 1
    fi
    sleep 5
  done
  serviceBinary="$natives/verqis-service"
  console="$natives/verqis"
  # Emulated, `zstd -19` takes four times as long.
  zstd() { "$natives"/zstd/ld-linux-* --library-path "$natives/zstd" "$natives/zstd/zstd" "$@"; }
else
  build_console "$flutter_arch" "$work/bin/verqis"
  serviceBinary="$work/bin/verqis-service"
  console="$work/bin/verqis"
fi

step "the layout"
rm -rf "$stage"
mkdir -p "$stage/opt/verqis" "$stage/usr/share/applications" \
  "$stage/usr/share/icons" "$stage/usr/lib/systemd/system"
cp -a "$bundle/." "$stage/opt/verqis/"
install -m 0755 "$serviceBinary" "$stage/opt/verqis/verqis-service"
install -D -m 0755 "$console" "$stage/opt/verqis/bin/verqis"
# A launcher without its snapshot installs all the same.
answer="$("$stage/opt/verqis/bin/verqis" version)"
if [ "${answer%%$'\n'*}" != "verqis $version" ]; then
  echo "The console answers \"$answer\", not verqis $version." >&2
  exit 1
fi
install -m 0644 "$here/io.verqis.client.desktop" "$stage/usr/share/applications/"
mv "$stage/opt/verqis/data/icons/hicolor" "$stage/usr/share/icons/"
rmdir "$stage/opt/verqis/data/icons"
install -m 0644 "$service/cmd/verqis-service/verqis-service.service" \
  "$stage/usr/lib/systemd/system/"

step "the dependencies the bundle links against"
depends="$(debian_depends "$stage/opt/verqis")"
echo "$depends"

# nfpm expands the environment in a few fields only, not in paths.
sed -e "s|\${VERQIS_VERSION}|$version|g" -e "s|\${VERQIS_RELEASE}|$release|g" \
  -e "s|\${VERQIS_STAGE}|$stage|g" -e "s|\${VERQIS_DEPENDS}|$depends|g" \
  -e "s|\${VERQIS_SCRIPTS}|$here|g" -e "s|\${VERQIS_ARCH}|$package_arch|g" \
  "$here/nfpm.yaml" > "$work/nfpm.yaml"
rm -rf "$packages"
mkdir -p "$packages"
for packager in deb rpm archlinux; do
  nfpm package --config "$work/nfpm.yaml" --packager "$packager" --target "$packages/"
done

step "the packages, compressed by zstd itself"
# nFPM compresses below zstd 19, so the .deb and the Arch package are packed again here.
for package in "$packages"/*.pkg.tar.zst; do
  rm -rf "$work/arch"
  mkdir -p "$work/arch"
  tar --zstd -xpf "$package" -C "$work/arch"
  (
    cd "$work/arch"
    rm .MTREE
    export LANG=C LC_COLLATE=POSIX
    shopt -s dotglob globstar
    printf '%s\0' **/* | bsdtar -cnf - --null --files-from - |
      bsdtar -czf .MTREE --format=mtree \
        --options='!all,use-set,type,uid,gid,mode,time,size,md5,sha256,link' @-
    printf '%s\0' **/* | bsdtar --no-fflags -cnf - --null --files-from - |
      zstd -19 -T0 -q -o "$package.zstd"
  )
  mv "$package.zstd" "$package"
done
for package in "$packages"/*.deb; do
  rm -rf "$work/deb"
  mkdir -p "$work/deb"
  (
    cd "$work/deb"
    ar x "$package"
    zstd -19 -T0 -q --rm data.tar
    rm "$package"
    ar rcD "$package" debian-binary control.tar* data.tar.zst
  )
  dpkg-deb --info "$package" >/dev/null
done

step "the archive"
archive="Verqis-$full-linux-$flutter_arch"
rm -rf "$work/$archive"
mv "$stage/opt/verqis" "$work/$archive"
cp -a "$bundle/data/icons" "$work/$archive/data/"
install -m 0644 "$here/io.verqis.client.desktop" "$work/$archive/"
install -m 0644 "$service/cmd/verqis-service/verqis-service.service" "$work/$archive/"
tar -C "$work" -cf - "$archive" | zstd -19 -T0 -q -o "$packages/$archive.tar.zst"

step "the packages into /out"
# Under another name until whole: a copy cut short is no package.
for package in "$packages"/*; do
  name="$(basename "$package")"
  # zstd writes piped input as 0600, which the host user cannot read.
  install -m 0644 "$package" "/out/.$name.partial"
  mv "/out/.$name.partial" "/out/$name"
done
ls -la /out
step "done"
