FROM docker.io/library/alpine:3.24

ARG XRAY_RELEASE="v26.12.22"

RUN apk add --no-cache bash ca-certificates curl ethtool haveged netcat-openbsd openssl tini unzip xz

RUN case "$(uname -m)" in \
    x86_64) machine=64 ;; \
    aarch64) machine=arm64-v8a ;; \
    armv7l) machine=arm32-v7a ;; \
    *) echo "Xray-core publishes no build for a $(uname -m) machine"; exit 1 ;; \
  esac && \
  curl -fL --retry 3 --connect-timeout 20 --max-time 600 -o /tmp/xray.zip \
    "https://github.com/XTLS/Xray-core/releases/download/${XRAY_RELEASE}/Xray-linux-${machine}.zip" && \
  unzip -o /tmp/xray.zip xray geoip.dat geosite.dat -d /usr/local/bin && \
  chmod a+x /usr/local/bin/xray && \
  rm -f /tmp/xray.zip && \
  mkdir -p /opt/amnezia/xray

# Idles until the client writes the real start.sh.
RUN printf '#!/bin/sh\nwhile true; do sleep 3600; done\n' > /opt/amnezia/start.sh && \
  chmod a+x /opt/amnezia/start.sh

ENTRYPOINT ["tini", "--", "/opt/amnezia/start.sh"]
