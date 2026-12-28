# debian_depends <bundle directory>. `ldconfig -p` crashes under emulation, so dpkg is asked.
debian_depends() {
  local bundle="$1" needed soname owned missing
  local -a outside=()
  needed="$(
    find "$bundle" -type f \( -name '*.so*' -o -perm -u+x \) -exec readelf -d {} + |
      sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u
  )" || return 1
  for soname in $needed; do
    [ -e "$bundle/lib/$soname" ] || outside+=("$soname")
  done
  if [ "${#outside[@]}" = 0 ]; then
    echo "The binaries in $bundle name no library." >&2
    return 1
  fi
  # Exits 1 when one is unowned, which is read off the answer instead.
  owned="$(dpkg -S "${outside[@]/#/*\/$library_dir\/}" 2>/dev/null)" || true
  missing="$(
    comm -23 <(printf '%s\n' "${outside[@]}" | sort -u) \
      <(printf '%s\n' "$owned" | sed 's|.*/||' | sort -u)
  )" || return 1
  if [ -n "$missing" ]; then
    echo "No package in this image carries" $missing >&2
    return 1
  fi
  printf '%s\n' "$owned" | cut -d: -f1 | sort -u |
    grep -v -e '^libc6$' -e '^libgcc-s1$' -e '^libstdc++6$' | paste -sd, -
}
