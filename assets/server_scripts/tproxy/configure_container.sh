#!/bin/sh
# The client reads the secret and both links off the report at the end.

given_secret='$TPROXY_SECRET'
regenerate='$TPROXY_REGENERATE_SECRET'
host='$TPROXY_HOSTNAME'
email='$TPROXY_ACME_EMAIL'
carrier='$TPROXY_CARRIER_MODE'
workers='$TPROXY_WORKERS'
https_port='$TPROXY_HTTPS_PORT'
http_port='$TPROXY_HTTP_PORT'

case "$carrier" in
  https | https-lanes | websocket | websocket-lanes) ;;
  *) carrier=https ;;
esac
case "$workers" in
  '' | *[!0-9]*) workers=1 ;;
esac
case "$https_port" in
  '' | *[!0-9]*) https_port=443 ;;
esac
case "$http_port" in
  '' | *[!0-9]*) http_port=80 ;;
esac

if [ -z "$host" ] || [ -z "$email" ]; then
  echo "[!] ERROR: TPROXY_HOSTNAME and TPROXY_ACME_EMAIL are required"
  exit 1
fi

mkdir -p /data/site /data/caddy

if [ "$regenerate" = 1 ]; then
  secret=
elif [ -n "$given_secret" ]; then
  secret=$given_secret
else
  secret=$(tr -d '[:space:]' < /data/secret 2> /dev/null)
fi
if ! printf '%s' "$secret" | grep -Eq '^[0-9a-fA-F]{32}$'; then
  secret=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
fi
printf '%s\n' "$secret" > /data/secret
chmod 600 /data/secret

{
  echo "hostname=$host"
  echo "email=$email"
  echo "carrier=$carrier"
  echo "workers=$workers"
  echo "http_port=$http_port"
  echo "https_port=$https_port"
} > /data/tproxy-meta

# A mark of its own, so that two servers do not serve one identical page.
mark=$(printf '%s%s' "$host" "$secret" | openssl dgst -sha256 -r | cut -c1-12)
{
  printf '<!doctype html>\n<meta charset="utf-8">\n<title>%s</title>\n' "$host"
  printf '<div style="font-family:sans-serif;margin:4em auto;max-width:30em">\n'
  printf '<h2>%s</h2>\n' "$host"
  printf '<p>Nothing is published under this name yet; it has been set aside for a coming site.</p>\n'
  printf '<p style="color:#999">ref %s</p>\n' "$mark"
  printf '</div>\n'
} > /data/site/index.html

{
  printf '{\n'
  printf '  "listen": "127.0.0.1:8080",\n'
  printf '  "admin_listen": "127.0.0.1:8081",\n'
  printf '  "enable_pprof": false,\n'
  printf '  "public_hostname": "%s",\n' "$host"
  printf '  "profiles_file": "/data/profiles.json",\n'
  printf '  "public_dir": "/data/site"\n'
  printf '}\n'
} > /data/config.json

rm -f /data/profiles.json
printf '{"profiles": [{"name": "default", "carrier_mode": "%s", "backend": "127.0.0.1:2398", "secret": "%s"}]}\n' \
  "$carrier" "$secret" > /data/profiles.json
chmod 0400 /data/profiles.json

fetch() {
  curl -fsS --max-time 15 "$1" -o "$2.new" && [ -s "$2.new" ] && mv -f "$2.new" "$2"
  rm -f "$2.new"
  [ -s "$2" ] || echo "[!] WARNING: $1 gave nothing; the proxy cannot reach Telegram without $2"
}
fetch https://core.telegram.org/getProxySecret /data/proxy-secret
fetch https://core.telegram.org/getProxyConfig /data/proxy-multi.conf

{
  printf '{\n\tadmin off\n'
  printf '\tservers {\n\t\tprotocols h1 h2\n'
  printf '\t\ttimeouts {\n\t\t\tread_header 10s\n\t\t\tread_body 60s\n\t\t}\n\t}\n}\n\n'
  printf '%s {\n' "$host"
  printf '\ttls %s\n' "$email"
  printf '\treverse_proxy 127.0.0.1:8080 {\n'
  printf '\t\theader_up X-Forwarded-For {remote_host}\n'
  printf '\t\theader_up X-Forwarded-Proto {scheme}\n'
  printf '\t\theader_up X-Forwarded-Host {host}\n'
  printf '\t\ttransport http {\n\t\t\tread_timeout 40s\n\t\t\twrite_timeout 40s\n\t\t}\n'
  printf '\t}\n}\n'
} > /data/Caddyfile

echo "[*] Secret: $secret"
echo "[*] Hostname: $host"
echo "[*] tg:// link: tg://webproxy?server=$host&secret=$secret"
echo "[*] t.me link: https://t.me/webproxy?server=$host&secret=$secret"
