# Not in /etc/fstab: the swap is for one build.
TOTAL=$(free -m | awk '/^Mem:/{print $2}'); \
SWAP=$(free -m | awk '/^Swap:/{print $2}'); \
if [ $((TOTAL + SWAP)) -lt 3000 ] && [ ! -f /verqis-build.swap ]; then \
  (sudo fallocate -l 2G /verqis-build.swap || sudo dd if=/dev/zero of=/verqis-build.swap bs=1M count=2048) && \
  sudo chmod 600 /verqis-build.swap && sudo mkswap /verqis-build.swap && sudo swapon /verqis-build.swap && \
  echo "Verqis added 2G of swap for this build"; \
fi
