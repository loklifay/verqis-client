#!/bin/sh
# start.sh runs telemt: a process left in docker exec would hold the SSH channel.

port='$TELEMT_PORT'
given_secret='$TELEMT_SECRET'
regenerate='$TELEMT_REGENERATE_SECRET'
tag='$TELEMT_TAG'
domain='$TELEMT_TLS_DOMAIN'
public_host='$TELEMT_PUBLIC_HOST'
user_name='$TELEMT_USER_NAME'
middle_proxy='$TELEMT_USE_MIDDLE_PROXY'
middle_proxy_nat_ip='$TELEMT_MIDDLE_PROXY_NAT_IP'
mask='$TELEMT_MASK'
tls_emulation='$TELEMT_TLS_EMULATION'
secure='$TELEMT_TOML_SECURE'
tls='$TELEMT_TOML_TLS'
additional='$TELEMT_ADDITIONAL_SECRETS'
server='$SERVER_IP_ADDRESS'

mkdir -p /data/tlsfront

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

[ -n "$user_name" ] || user_name=amnezia

{
  echo '[general]'
  echo "use_middle_proxy = $middle_proxy"
  echo 'log_level = "normal"'
  [ -n "$tag" ] && echo "ad_tag = \"$tag\""
  [ -n "$middle_proxy_nat_ip" ] && echo "middle_proxy_nat_ip = \"$middle_proxy_nat_ip\""
  echo
  echo '[general.modes]'
  echo 'classic = false'
  echo "secure = $secure"
  echo "tls = $tls"
  echo
  echo '[general.links]'
  echo 'show = "*"'
  [ -n "$public_host" ] && echo "public_host = \"$public_host\""
  echo "public_port = $port"
  echo
  echo '[server]'
  echo "port = $port"
  echo
  echo '[[server.listeners]]'
  echo 'ip = "0.0.0.0"'
  echo
  echo '[server.api]'
  echo 'enabled = true'
  echo 'listen = "0.0.0.0:9091"'
  echo 'whitelist = ["127.0.0.0/8"]'
  echo
  echo '[censorship]'
  echo "tls_domain = \"$domain\""
  echo "mask = $mask"
  echo "tls_emulation = $tls_emulation"
  echo 'tls_front_dir = "/data/tlsfront"'
  echo
  echo '[access.users]'
  echo "\"$user_name\" = \"$secret\""
  index=0
  for extra in $(printf '%s' "$additional" | tr ',' ' '); do
    printf '%s' "$extra" | grep -Eq '^[0-9a-fA-F]{32}$' || continue
    index=$((index + 1))
    echo "extra_$index = \"$extra\""
  done
} > /data/config.toml

printf '%s\n' "$secret" > /data/secret
chmod 600 /data/secret

host=${public_host:-$server}
if [ "$tls" = true ]; then
  link_secret=ee$secret$(printf '%s' "$domain" | od -An -v -tx1 | tr -d ' \n')
else
  link_secret=dd$secret
fi

echo "[*] Secret: $secret"
echo "[*] tg:// link: tg://proxy?server=$host&port=$port&secret=$link_secret"
echo "[*] t.me link: https://t.me/proxy?server=$host&port=$port&secret=$link_secret"
