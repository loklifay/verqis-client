# REBOOT_REQUIRED is unknown where the machine shares its kernel.
pm=; reboot=no; \
if command -v apt-get > /dev/null 2>&1; then pm=apt-get; \
elif command -v dnf > /dev/null 2>&1; then pm=dnf; \
elif command -v yum > /dev/null 2>&1; then pm=yum; \
elif command -v zypper > /dev/null 2>&1; then pm=zypper; \
elif command -v pacman > /dev/null 2>&1; then pm=pacman; \
elif command -v apk > /dev/null 2>&1; then pm=apk; \
elif [ "$(uname -s)" = FreeBSD ] && command -v pkg > /dev/null 2>&1; then pm=pkg; \
else echo "Packet manager not found"; echo PACKAGES_UPDATE_FAILED; exit 1; \
fi; \
locale_env=; \
case "${LC_ALL:-${LANG:-}}" in \
  en_US.UTF-8 | C.UTF-8 | C) ;; \
  *) LC_ALL=C; LANG=C; export LC_ALL LANG; locale_env="LC_ALL=C LANG=C" ;; \
esac; \
dist=$(sed -n 's/^ID=//p' /etc/os-release 2> /dev/null | tr -d '"'); \
echo "Dist: ${dist:-unknown}, packet manager: $pm"; \
case $pm in \
  apt-get) manager() { sudo -n env $locale_env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get "$@"; } ;; \
  pkg) manager() { sudo -n env $locale_env ASSUME_ALWAYS_YES=yes pkg "$@"; } ;; \
  *) manager() { sudo -n env $locale_env "$pm" "$@"; } ;; \
esac; \
status=0; \
case $pm in \
  apt-get | apk | pkg) manager update; status=$? ;; \
  dnf | yum) manager -y makecache; status=$? ;; \
  zypper) manager --non-interactive refresh; status=$? ;; \
esac; \
if [ "$pm" != pacman ]; then echo "Package index update exit code: $status"; fi; \
if [ "$status" -ne 0 ]; then echo PACKAGES_UPDATE_FAILED; exit 1; fi; \
case $pm in \
  apt-get) manager -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold dist-upgrade; status=$? ;; \
  dnf) manager -y upgrade; status=$? ;; \
  yum) manager -y update; status=$? ;; \
  zypper) \
    manager --non-interactive update --auto-agree-with-licenses; status=$?; \
    if [ "$status" -eq 103 ]; then manager --non-interactive update --auto-agree-with-licenses; status=$?; fi; \
    if [ "$status" -eq 102 ]; then status=0; reboot=yes; fi ;; \
  pacman) manager -Syu --noconfirm; status=$? ;; \
  apk | pkg) manager upgrade; status=$? ;; \
esac; \
echo "Package upgrade exit code: $status"; \
if [ "$status" -ne 0 ]; then echo PACKAGES_UPDATE_FAILED; exit 1; fi; \
echo PACKAGES_UPDATED; \
if [ "$reboot" = yes ]; then :; \
elif [ -f /var/run/reboot-required ] || [ -f /run/reboot-required ]; then reboot=yes; \
elif [ "$pm" = pkg ]; then \
  if [ "$(freebsd-version -r)" = "$(freebsd-version -u)" ]; then reboot=unknown; else reboot=yes; fi; \
elif [ -z "$(ls -A /lib/modules 2> /dev/null)" ]; then reboot=unknown; \
elif [ ! -d "/lib/modules/$(uname -r)" ]; then reboot=yes; \
else \
  booted=$(awk '/^btime/ { print $2 }' /proc/stat 2> /dev/null); \
  for dependencies in /lib/modules/*/modules.dep; do \
    [ -f "$dependencies" ] && [ "$(stat -c %Y "$dependencies" 2> /dev/null || echo 0)" -gt "${booted:-0}" ] && reboot=yes; \
  done; \
  if [ "$reboot" = no ] && command -v needs-restarting > /dev/null 2>&1; then \
    needs-restarting -r > /dev/null 2>&1; \
    [ $? -eq 1 ] && reboot=yes; \
  fi; \
fi; \
echo "REBOOT_REQUIRED=$reboot"
