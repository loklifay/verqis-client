#!/bin/sh

for proxy in "$(command -v 3proxy)" /bin/3proxy /usr/bin/3proxy /usr/local/bin/3proxy; do
  if [ -n "$proxy" ] && [ -x "$proxy" ]; then
    exec "$proxy" /usr/local/3proxy/conf/3proxy.cfg
  fi
done

echo "[!] ERROR: the image carries no 3proxy"
while true; do
  sleep 3600
done
