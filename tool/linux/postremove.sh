#!/bin/sh
# On a purge only: the kill switch mode and the last session outlive a removal.
case "$1" in
  purge)
    rm -rf /var/lib/verqis /var/log/verqis
    ;;
esac
if [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
fi
