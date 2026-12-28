FROM docker.io/amneziavpn/amneziawg-go:latest

RUN apk add --no-cache bash curl ethtool iproute2 iptables tini

# Idles until the client writes the real start.sh.
RUN mkdir -p /opt/amnezia && \
  printf '#!/bin/sh\nwhile true; do sleep 3600; done\n' > /opt/amnezia/start.sh && \
  chmod a+x /opt/amnezia/start.sh

ENTRYPOINT ["tini", "--", "/opt/amnezia/start.sh"]
