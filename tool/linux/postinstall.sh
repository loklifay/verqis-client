#!/bin/sh
set -e
if [ -d /run/systemd/system ]; then
  systemctl daemon-reload
  systemctl enable verqis-service.service
  systemctl restart verqis-service.service
else
  /opt/verqis/verqis-service install ||
    echo "verqis-service: not registered with this init; run /opt/verqis/verqis-service install" >&2
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true
fi
