FROM docker.io/library/debian:12-slim

RUN apt-get update && \
  apt-get install -y --no-install-recommends binutils ca-certificates curl jq openssl tar && \
  rm -rf /var/lib/apt/lists/*

RUN set -eu; \
  case "$(uname -m)" in \
    x86_64) machine=x86_64 ;; \
    aarch64) machine=aarch64 ;; \
    *) echo "telemt publishes no build for a $(uname -m) machine"; exit 1 ;; \
  esac; \
  fetch() { curl -fsSL --retry 5 --retry-delay 3 --connect-timeout 20 --max-time 300 "$@"; }; \
  assets=$(fetch https://api.github.com/repos/telemt/telemt/releases/latest | jq -r '.assets[].browser_download_url'); \
  archive=$(printf '%s\n' "$assets" | grep -E "$machine" | grep -E 'musl' | grep -E '\.tar\.gz$' | head -n 1); \
  [ -n "$archive" ] || { echo "the latest telemt release has no musl archive for $machine"; exit 1; }; \
  checksum=$(printf '%s\n' "$assets" | grep -Fx "$archive.sha256" || true); \
  [ -n "$checksum" ] || { echo "the latest telemt release publishes no SHA-256 for $archive"; exit 1; }; \
  mkdir -p /tmp/telemt; \
  fetch -o /tmp/telemt/telemt.tar.gz "$archive"; \
  expected=$(fetch "$checksum" | grep -Eo '[0-9a-fA-F]{64}' | head -n 1); \
  echo "$expected  /tmp/telemt/telemt.tar.gz" | sha256sum -c -; \
  tar -xzf /tmp/telemt/telemt.tar.gz -C /tmp/telemt; \
  binary=$(find /tmp/telemt -type f -name telemt | head -n 1); \
  [ -n "$binary" ] || { echo "the telemt archive holds no telemt binary"; exit 1; }; \
  install -m 755 "$binary" /usr/local/bin/telemt; \
  strip /usr/local/bin/telemt || true; \
  rm -rf /tmp/telemt

# Idles until the client writes the real start.sh.
RUN mkdir -p /opt/amnezia /data && \
  printf '#!/bin/sh\nwhile true; do sleep 3600; done\n' > /opt/amnezia/start.sh && \
  chmod a+x /opt/amnezia/start.sh

VOLUME /data

ENTRYPOINT ["sh", "/opt/amnezia/start.sh"]
