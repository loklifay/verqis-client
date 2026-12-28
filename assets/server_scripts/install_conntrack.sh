if command -v conntrack > /dev/null 2>&1 || [ -x /usr/sbin/conntrack ] || [ -x /sbin/conntrack ]; then \
  echo "conntrack is already installed"; exit 0; \
fi; \
if command -v apt-get > /dev/null 2>&1; then \
  as_root="sudo -n env DEBIAN_FRONTEND=noninteractive"; update="apt-get update -y -q"; install="apt-get install -y -q conntrack"; \
elif command -v dnf > /dev/null 2>&1; then \
  as_root="sudo -n"; update="dnf makecache -y -q"; install="dnf install -y -q conntrack-tools"; \
elif command -v yum > /dev/null 2>&1; then \
  as_root="sudo -n"; update="yum makecache -y -q"; install="yum install -y -q conntrack-tools"; \
elif command -v zypper > /dev/null 2>&1; then \
  as_root="sudo -n"; update="zypper --non-interactive -q refresh"; install="zypper --non-interactive -q install conntrack-tools"; \
elif command -v pacman > /dev/null 2>&1; then \
  as_root="sudo -n"; update="pacman -Sy --noconfirm"; install="pacman -S --noconfirm --needed conntrack-tools"; \
else \
  echo "Packet manager not found"; exit 0; \
fi; \
$as_root $update; \
$as_root $install; \
if command -v conntrack > /dev/null 2>&1 || [ -x /usr/sbin/conntrack ] || [ -x /sbin/conntrack ]; then \
  echo "conntrack is installed"; \
else \
  echo "conntrack was not installed"; \
fi
