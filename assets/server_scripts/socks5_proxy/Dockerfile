FROM docker.io/3proxy/3proxy:0.9.5

USER root

# Idles until the client writes the real start.sh.
RUN mkdir -p /opt/amnezia /usr/local/3proxy/conf /usr/local/3proxy/logs && \
  printf '#!/bin/sh\nwhile true; do sleep 3600; done\n' > /opt/amnezia/start.sh && \
  chmod a+x /opt/amnezia/start.sh

ENTRYPOINT ["sh", "/opt/amnezia/start.sh"]
