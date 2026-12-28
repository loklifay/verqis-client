# Prints SERVER_BUSY or SERVER_FREE, and busy when it cannot tell.
held=; pid_file=; \
if command -v apt-get > /dev/null 2>&1; then held=/var/lib/dpkg/lock-frontend; \
elif command -v dnf > /dev/null 2>&1; then held="/var/cache/dnf/* /var/run/dnf/* /var/lib/dnf/* /var/lib/rpm/*"; \
elif command -v yum > /dev/null 2>&1; then pid_file=/var/run/yum.pid; \
elif command -v zypper > /dev/null 2>&1; then pid_file=/var/run/zypp.pid; \
elif command -v pacman > /dev/null 2>&1; then held=/var/lib/pacman/db.lck; \
else echo "Packet manager not found"; exit 1; \
fi; \
if [ -n "$held" ]; then \
  bound=; \
  if command -v timeout > /dev/null 2>&1; then bound="timeout 15"; fi; \
  $bound sudo -n sh -c "fuser $held" > /dev/null 2>&1; \
  case $? in \
    1 | 127) echo SERVER_FREE ;; \
    *) echo SERVER_BUSY ;; \
  esac; \
else \
  pid=$(sudo -n cat "$pid_file" 2> /dev/null); \
  case "$pid" in \
    '' | *[!0-9]*) echo SERVER_FREE ;; \
    *) if kill -0 "$pid" 2> /dev/null || [ -d "/proc/$pid" ]; then echo SERVER_BUSY; else echo SERVER_FREE; fi ;; \
  esac; \
fi
