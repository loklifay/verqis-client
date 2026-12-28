FROM docker.io/amneziavpn/mtproxy:latest

USER root

# Idles until the client writes the real start.sh.
RUN mkdir -p /opt/amnezia /data && \
  printf '#!/bin/sh\nwhile true; do sleep 3600; done\n' > /opt/amnezia/start.sh && \
  chmod a+x /opt/amnezia/start.sh

VOLUME /data

ENTRYPOINT ["sh", "/opt/amnezia/start.sh"]
