#!/bin/sh
# pacman passes a version, not a verb, so preremove.sh would never match.
/opt/verqis/verqis-service killswitch release || true
if [ -d /run/systemd/system ]; then
  systemctl disable --now verqis-service.service || true
else
  /opt/verqis/verqis-service uninstall || true
fi
