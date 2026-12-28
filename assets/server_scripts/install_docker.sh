# The client takes the word for a held package manager anywhere in this output as busy.
if command -v apt-get > /dev/null 2>&1; then \
  pm=apt-get; update="apt-get update -y -q"; install="apt-get install -y -q"; try="apt-get install -s"; \
  docker_package=docker.io; docker_flags=--install-recommends; which_package=debianutils; \
  frontend="DEBIAN_FRONTEND=noninteractive"; \
elif command -v dnf > /dev/null 2>&1; then \
  pm=dnf; update="dnf makecache -y -q"; install="dnf install -y -q"; try="dnf install --assumeno"; \
  docker_package=docker; docker_flags=; which_package=which; frontend=; \
elif command -v yum > /dev/null 2>&1; then \
  pm=yum; update="yum makecache -y -q"; install="yum install -y -q"; try="yum install --assumeno"; \
  docker_package=docker; docker_flags=; which_package=which; frontend=; \
elif command -v zypper > /dev/null 2>&1; then \
  pm=zypper; update="zypper --non-interactive -q refresh"; install="zypper --non-interactive -q install"; try="zypper --non-interactive install --dry-run"; \
  docker_package=docker; docker_flags=; which_package=which; frontend=; \
elif command -v pacman > /dev/null 2>&1; then \
  pm=pacman; update="pacman -Sy --noconfirm"; install="pacman -S --noconfirm --needed"; try="pacman -S --print"; \
  docker_package=docker; docker_flags=; which_package=which; frontend=; \
else \
  echo "Packet manager not found"; exit 1; \
fi; \
locale_env=; \
case "${LC_ALL:-${LANG:-}}" in \
  en_US.UTF-8 | C.UTF-8 | C) ;; \
  *) LC_ALL=C; LANG=C; export LC_ALL LANG; locale_env="LC_ALL=C LANG=C" ;; \
esac; \
dist=$(sed -n 's/^ID=//p' /etc/os-release 2> /dev/null | tr -d '"'); \
echo "Dist: ${dist:-unknown}, packet manager: $pm, install: $install, update: $update, docker package: $docker_package, LANG: ${LANG:-}"; \
as_root="sudo -n env $locale_env $frontend"; \
updated=; \
if ! command -v sudo > /dev/null 2>&1; then \
  env $locale_env $frontend $update; updated=1; \
  env $locale_env $frontend $install sudo; \
fi; \
missing=; \
command -v which > /dev/null 2>&1 || missing="$missing $which_package"; \
command -v fuser > /dev/null 2>&1 || [ -x /usr/sbin/fuser ] || [ -x /sbin/fuser ] || missing="$missing psmisc"; \
command -v lsof > /dev/null 2>&1 || [ -x /usr/sbin/lsof ] || [ -x /sbin/lsof ] || missing="$missing lsof"; \
if [ -n "$missing" ]; then \
  [ -n "$updated" ] || { $as_root $update; updated=1; }; \
  $as_root $install $missing; \
fi; \
if ! command -v docker > /dev/null 2>&1; then \
  [ -n "$updated" ] || { $as_root $update; updated=1; }; \
  if $as_root $try $docker_package 2>&1 | grep -qi podman; then \
    echo "Container runtime is not supported"; exit 1; \
  fi; \
  $as_root $install $docker_flags $docker_package; \
  sleep 5; \
  sudo -n systemctl enable docker; \
  sudo -n systemctl start docker; \
fi; \
if [ "$(cat /sys/module/apparmor/parameters/enabled 2> /dev/null)" = Y ] && \
  ! command -v apparmor_parser > /dev/null 2>&1 && [ ! -x /sbin/apparmor_parser ] && [ ! -x /usr/sbin/apparmor_parser ]; then \
  $as_root $install apparmor; \
fi; \
if ! sudo -n docker info > /dev/null 2>&1; then \
  sleep 5; \
  sudo -n systemctl start docker > /dev/null 2>&1 || sudo -n systemctl start podman.socket > /dev/null 2>&1; \
  sleep 5; \
  sudo -n docker info > /dev/null 2>&1 || echo "Container runtime service not running"; \
fi; \
docker --version; \
echo "$(uname -s) $(uname -r)"
