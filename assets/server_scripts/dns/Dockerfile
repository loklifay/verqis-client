FROM docker.io/library/alpine:3.22

RUN apk add --no-cache ca-certificates drill tini unbound

# forward/*.conf holds the root forward-zone, which comes last in the server clause.
RUN mkdir -p /opt/unbound/etc/unbound/var /opt/unbound/etc/unbound/verqis/forward && \
  printf '%s\n' \
  'server:' \
  '  directory: "/opt/unbound/etc/unbound"' \
  '  chroot: ""' \
  '  username: "unbound"' \
  '  pidfile: ""' \
  '  interface: 0.0.0.0' \
  '  do-ip4: yes' \
  '  do-ip6: no' \
  '  do-udp: yes' \
  '  do-tcp: yes' \
  '  access-control: 127.0.0.0/8 allow' \
  '  access-control: 10.0.0.0/8 allow' \
  '  access-control: 172.16.0.0/12 allow' \
  '  access-control: 192.168.0.0/16 allow' \
  '  hide-identity: yes' \
  '  hide-version: yes' \
  '  harden-glue: yes' \
  '  harden-dnssec-stripped: yes' \
  '  qname-minimisation: yes' \
  '  prefetch: yes' \
  '  num-threads: 1' \
  '  msg-cache-size: 16m' \
  '  rrset-cache-size: 32m' \
  '  verbosity: 0' \
  '  use-syslog: no' \
  '  logfile: ""' \
  '  tls-cert-bundle: /etc/ssl/certs/ca-certificates.crt' \
  '  auto-trust-anchor-file: "/opt/unbound/etc/unbound/var/root.key"' \
  '  include: /opt/unbound/etc/unbound/forward-records.conf' \
  'remote-control:' \
  '  control-enable: no' \
  > /opt/unbound/etc/unbound/unbound.conf && \
  printf '%s\n' \
  'ede: yes' \
  'include: /opt/unbound/etc/unbound/verqis/*.conf' \
  'domain-insecure: "coin."' \
  'domain-insecure: "emc."' \
  'domain-insecure: "lib."' \
  'domain-insecure: "bazar."' \
  'domain-insecure: "enum."' \
  'stub-zone:' \
  '   name: "coin."' \
  '   stub-host: seed1.emercoin.com' \
  '   stub-host: seed2.emercoin.com' \
  '   stub-first: yes' \
  'stub-zone:' \
  '   name: "emc."' \
  '   stub-host: seed1.emercoin.com' \
  '   stub-host: seed2.emercoin.com' \
  '   stub-first: yes' \
  'stub-zone:' \
  '   name: "lib."' \
  '   stub-host: seed1.emercoin.com' \
  '   stub-host: seed2.emercoin.com' \
  '   stub-first: yes' \
  'stub-zone:' \
  '   name: "bazar."' \
  '   stub-host: seed1.emercoin.com' \
  '   stub-host: seed2.emercoin.com' \
  '   stub-first: yes' \
  'stub-zone:' \
  '   name: "enum."' \
  '   stub-host: seed1.emercoin.com' \
  '   stub-host: seed2.emercoin.com' \
  '   stub-first: yes' \
  'include: /opt/unbound/etc/unbound/verqis/forward/*.conf' \
  > /opt/unbound/etc/unbound/forward-records.conf && \
  printf '%s\n' \
  'forward-zone:' \
  '   name: .' \
  '   forward-tls-upstream: yes' \
  '   forward-addr: 1.1.1.1@853#cloudflare-dns.com' \
  '   forward-addr: 1.0.0.1@853#cloudflare-dns.com' \
  > /opt/unbound/etc/unbound/upstream.default && \
  cp /opt/unbound/etc/unbound/upstream.default /opt/unbound/etc/unbound/verqis/forward/upstream.conf && \
  { unbound-anchor -a /opt/unbound/etc/unbound/var/root.key || true; } && \
  test -s /opt/unbound/etc/unbound/var/root.key && \
  chown -R unbound:unbound /opt/unbound/etc/unbound/var && \
  unbound-checkconf /opt/unbound/etc/unbound/unbound.conf

# unbound as PID 1 reaps no orphans.
ENTRYPOINT ["tini", "--"]
CMD ["/bin/sh", "-c", "data=/opt/unbound/etc/unbound/verqis; if [ ! -d \"$data/forward\" ]; then mkdir -p \"$data/forward\" && cp /opt/unbound/etc/unbound/upstream.default \"$data/forward/upstream.conf\"; fi; if [ -x \"$data/managed-rules/serve\" ]; then nc -lk -s 172.29.172.254 -p 8453 -e \"$data/managed-rules/serve\" & fi; exec unbound -d -c /opt/unbound/etc/unbound/unbound.conf"]
