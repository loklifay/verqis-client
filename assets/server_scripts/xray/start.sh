#!/bin/bash
# A core that exits leaves the container up: the client looks for its process.

# A network card can take a UDP packet to cut up itself and lose it: cut here instead.
for card in eth0 eth1; do
  ethtool -K "$card" tx-udp-segmentation off > /dev/null 2>&1
done

killall xray > /dev/null 2>&1
for attempt in 1 2 3 4 5; do
  pidof xray > /dev/null 2>&1 || break
  sleep 1
done

site=/opt/amnezia/xray/site

# The core dies with the site REALITY hands strangers to, so a fallen one is raised again.
serve_site() {
  while true; do
    command -v caddy > /dev/null 2>&1 || apk add --no-cache caddy > /dev/null 2>&1
    GOMEMLIMIT=48MiB caddy run --config "$site/Caddyfile" --adapter caddyfile > /dev/null 2>&1
    sleep 2
  done
}

if [ -s "$site/Caddyfile" ]; then
  if ls "$site"/caddy/certificates/*/"$(cat "$site/domain")"/*.crt > /dev/null 2>&1; then
    # The core learns the site once, as it starts.
    serve_site &
    for attempt in $(seq 30); do
      nc -z 127.0.0.1 8443 && break
      sleep 1
    done
  else
    # The certificate is asked for through the core, which has to listen first.
    (
      for attempt in $(seq 60); do
        nc -z 127.0.0.1 443 && break
        sleep 1
      done
      serve_site
    ) &
  fi
fi

if [ -f /opt/amnezia/xray/server.json ]; then
  xray run -config /opt/amnezia/xray/server.json
fi

while true; do
  sleep 3600
done
