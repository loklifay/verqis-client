#!/bin/sh
# Exiting without a secret would only restart the container in a loop.

server_address='$SERVER_IP_ADDRESS'

secret=$(tr -d '[:space:]' < /data/secret 2> /dev/null)
if [ -z "$secret" ]; then
  echo "/data/secret is missing: the proxy waits for its configuration"
  while true; do
    sleep 3600
  done
fi

workers=$(sed -n 's/^workers=//p' /data/tproxy-meta 2> /dev/null)
case "$workers" in
  '' | *[!0-9]*) workers=1 ;;
esac

for file in /data/proxy-secret /data/proxy-multi.conf /data/config.json /data/Caddyfile; do
  [ -s "$file" ] || echo "[!] WARNING: $file is missing or empty"
done

export XDG_DATA_HOME=/data/caddy XDG_CONFIG_HOME=/data/caddy

# Prints internal:external, or nothing unless both are known and differ.
nat_info() {
  internal=
  for address in $(hostname -i 2> /dev/null) $(hostname -I 2> /dev/null); do
    case "$address" in
      *:*) ;;
      *.*.*.*) internal=$address; break ;;
    esac
  done
  external=$server_address
  if [ -z "$external" ]; then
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
  set -- -u root -p 8888 -H 2398 -S "$secret" --aes-pwd /data/proxy-secret -M "$workers" -C 60000 --allow-skip-dh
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

stop() {
  kill "$proxy" "$server" "$caddy" 2> /dev/null
  wait
  exit "$1"
}
trap 'stop 0' TERM INT

launch "$(nat_info)"
tproxy-server -config /data/config.json &
server=$!
caddy run --config /data/Caddyfile --adapter caddyfile &
caddy=$!

now=$(date +%s)
nat_due=$((now + 3600))
list_due=$((now + 86400))

while true; do
  sleep 60 &
  wait $!
  if ! kill -0 "$proxy" 2> /dev/null; then
    wait "$proxy"
    stop $?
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
