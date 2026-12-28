FROM docker.io/library/alpine:3.24

# Since 3.24 nothing else brings iptables, and the tunnel would come up without NAT.
RUN apk add --no-cache wireguard-tools iproute2 iptables bash curl tini

# Ubuntu's AppArmor confines both by path, in a privileged container too.
RUN mkdir -p /usr/local/bin && mv /usr/bin/wg /usr/bin/wg-quick /usr/local/bin/

# Idles until the client writes the real start.sh.
RUN mkdir -p /opt/amnezia && \
  printf '#!/bin/sh\nwhile true; do sleep 3600; done\n' > /opt/amnezia/start.sh && \
  chmod a+x /opt/amnezia/start.sh

ENTRYPOINT ["tini", "--", "/opt/amnezia/start.sh"]
