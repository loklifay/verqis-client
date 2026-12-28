#!/bin/sh
# Exiting without a config would only restart the container in a loop.

if [ ! -f /data/config.toml ]; then
  echo "/data/config.toml is missing: telemt waits for its configuration"
  while true; do
    sleep 3600
  done
fi

mkdir -p /data/tlsfront
exec telemt /data/config.toml
