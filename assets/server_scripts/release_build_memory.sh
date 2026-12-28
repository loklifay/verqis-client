# Only its own file: a /swapfile is the machine owner's.
if [ -f /verqis-build.swap ]; then \
  sudo swapoff /verqis-build.swap 2>/dev/null; \
  sudo rm -f /verqis-build.swap; \
fi
