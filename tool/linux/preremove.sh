#!/bin/sh
# The kill switch comes off first, or a strict mode would keep the machine blocked.
case "$1" in
  remove|0)
    /opt/verqis/verqis-service killswitch release || true
    if [ -d /run/systemd/system ]; then
      systemctl disable --now verqis-service.service || true
    else
      /opt/verqis/verqis-service uninstall || true
    fi
    ;;
esac
