#!/bin/sh
# The client reads the secret and both links off the report at the end.

port='$MTPROXY_PORT'
given_secret='$MTPROXY_SECRET'
regenerate='$MTPROXY_REGENERATE_SECRET'
tag='$MTPROXY_TAG'
mode='$MTPROXY_TRANSPORT_MODE'
domain='$MTPROXY_TLS_DOMAIN'
public_host='$MTPROXY_PUBLIC_HOST'
additional='$MTPROXY_ADDITIONAL_SECRETS'
workers_mode='$MTPROXY_WORKERS_MODE'
workers='$MTPROXY_WORKERS'
nat_enabled='$MTPROXY_NAT_ENABLED'
nat_internal='$MTPROXY_NAT_INTERNAL_IP'
nat_external='$MTPROXY_NAT_EXTERNAL_IP'

mkdir -p /data

fetch() {
  curl -fsS --max-time 30 "$1" -o "$2.new" && [ -s "$2.new" ] && mv -f "$2.new" "$2"
  rm -f "$2.new"
  [ -s "$2" ] || echo "[!] WARNING: $1 gave nothing; the proxy cannot reach Telegram without $2"
}
fetch https://core.telegram.org/getProxySecret /data/proxy-secret
fetch https://core.telegram.org/getProxyConfig /data/proxy-multi.conf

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

found=
for service in https://api.ipify.org https://ifconfig.me/ip https://icanhazip.com; do
  found=$(curl -fsS --max-time 5 "$service" 2> /dev/null | tr -d '[:space:]')
  [ -n "$found" ] && break
done
host=${public_host:-$found}

{
  echo "mode=$mode"
  echo "domain=$domain"
  echo "tag=$tag"
  echo "additional=$additional"
  echo "workers_mode=$workers_mode"
  echo "workers=$workers"
  echo "nat_enabled=$nat_enabled"
  echo "nat_internal=$nat_internal"
  echo "nat_external=$nat_external"
  echo "public_host=$public_host"
} > /data/mtproxy-meta

faketls=
if [ "$mode" = faketls ] && [ -n "$domain" ]; then
  faketls=ee$secret$(printf '%s' "$domain" | od -An -v -tx1 | tr -d ' \n')
  link_secret=$faketls
else
  link_secret=dd$secret
fi

echo "[*] Secret: $secret"
echo "[*] FakeTLS: $faketls"
echo "[*] tg:// link: tg://proxy?server=$host&port=$port&secret=$link_secret"
echo "[*] t.me link: https://t.me/proxy?server=$host&port=$port&secret=$link_secret"
