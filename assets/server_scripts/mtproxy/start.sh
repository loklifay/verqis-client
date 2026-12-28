#!/bin/sh
# Exiting without a secret would only restart the container in a loop.

port='$MTPROXY_PORT'
tag='$MTPROXY_TAG'
mode='$MTPROXY_TRANSPORT_MODE'
domain='$MTPROXY_TLS_DOMAIN'
additional='$MTPROXY_ADDITIONAL_SECRETS'
workers='$MTPROXY_WORKERS'
nat_enabled='$MTPROXY_NAT_ENABLED'
nat_internal='$MTPROXY_NAT_INTERNAL_IP'
nat_external='$MTPROXY_NAT_EXTERNAL_IP'

secret=$(tr -d '[:space:]' < /data/secret 2> /dev/null)
if [ -z "$secret" ]; then
  echo "/data/secret is missing: the proxy waits for its configuration"
  while true; do
    sleep 3600
  done
fi

case "$workers" in
  '' | *[!0-9]*) workers=0 ;;
esac
[ "$workers" -gt 19 ] && workers=19

# Prints internal:external, or nothing unless both are known and differ.
nat_info() {
  if [ "$nat_enabled" = 1 ] && [ -n "$nat_internal" ] && [ -n "$nat_external" ]; then
    internal=$nat_internal
    external=$nat_external
  else
    internal=
    for address in $(hostname -i 2> /dev/null) $(hostname -I 2> /dev/null); do
      case "$address" in
        *:*) ;;
        *.*.*.*) internal=$address; break ;;
      esac
    done
    external=
    for service in https://api.ipify.org https://ifconfig.me/ip; do
      external=$(curl -4 -fsS --max-time 5 "$service" 2> /dev/null | tr -d '[:space:]')
      [ -n "$external" ] && break
    done
  fi
  if [ -n "$internal" ] && [ -n "$external" ] && [ "$internal" != "$external" ]; then
    echo "$internal:$external"
  fi
}

launch() {
  running_nat=$1
  set -- -u root -p 2398 -H "$port" -S "$secret"
  for extra in $(printf '%s' "$additional" | tr ',' ' '); do
    set -- "$@" -S "$extra"
  done
  set -- "$@" --aes-pwd /data/proxy-secret -M "$workers" -C 60000 --allow-skip-dh
  [ -n "$tag" ] && set -- "$@" -P "$tag"
  [ "$mode" = faketls ] && [ -n "$domain" ] && set -- "$@" --domain "$domain"
  [ -n "$running_nat" ] && set -- "$@" --nat-info "$running_nat"
  mtproto-proxy "$@" /data/proxy-multi.conf &
  proxy=$!
}

restart() {
  kill "$proxy" 2> /dev/null
  wait "$proxy" 2> /dev/null
  launch "$1"
}

# An error page must not replace the list, so it needs a proxy_for line.
refresh_list() {
  curl -fsS --max-time 30 https://core.telegram.org/getProxyConfig -o /data/proxy-multi.conf.new 2> /dev/null &&
    grep -q '^proxy_for ' /data/proxy-multi.conf.new &&
    mv -f /data/proxy-multi.conf.new /data/proxy-multi.conf
  status=$?
  rm -f /data/proxy-multi.conf.new
  return $status
}

trap 'kill "$proxy" 2> /dev/null; wait "$proxy" 2> /dev/null; exit 0' TERM INT

launch "$(nat_info)"
now=$(date +%s)
nat_due=$((now + 3600))
list_due=$((now + 86400))

while true; do
  sleep 60 &
  wait $!
  if ! kill -0 "$proxy" 2> /dev/null; then
    wait "$proxy"
    exit $?
  fi
  now=$(date +%s)
  if [ "$now" -ge "$list_due" ]; then
    if refresh_list; then
      list_due=$((now + 86400))
      restart "$running_nat"
    else
      list_due=$((now + 3600))
    fi
  fi
  if [ "$now" -ge "$nat_due" ]; then
    nat_due=$((now + 3600))
    current=$(nat_info)
    [ "$current" != "$running_nat" ] && restart "$current"
  fi
done
