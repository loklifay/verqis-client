# The groups are never printed: a name such as google-sudoers reads as a refusal.
check="uname -a"; \
if command -v apt-get > /dev/null 2>&1; then check="apt-get --version"; \
elif command -v dnf > /dev/null 2>&1; then check="dnf --version"; \
elif command -v yum > /dev/null 2>&1; then check="yum --version"; \
elif command -v zypper > /dev/null 2>&1; then check="zypper --version"; \
elif command -v pacman > /dev/null 2>&1; then check="pacman --version"; \
fi; \
user=$(whoami 2> /dev/null); \
[ -n "$user" ] || user=${HOME##*/}; \
case "${LC_ALL:-${LANG:-}}" in \
  en_US.UTF-8 | C.UTF-8 | C) ;; \
  *) LC_ALL=C; LANG=C; export LC_ALL LANG ;; \
esac; \
if command -v sudo > /dev/null 2>&1; then sudo -k; fi; \
cd ~; \
if [ "$user" = root ] || id -Gn "$user" 2> /dev/null | tr ' ' '\n' | grep -qxE 'sudo|wheel'; then \
  if [ "$user" != root ]; then echo sudo_group=yes; fi; \
  if [ "$user" = root ] && ! command -v sudo > /dev/null 2>&1; then \
    $check > /dev/null; \
  else \
    sudo -n -u "$user" $check > /dev/null; \
    sudo -n $check > /dev/null; \
  fi; \
fi
