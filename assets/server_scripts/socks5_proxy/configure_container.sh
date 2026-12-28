#!/bin/sh
# 3proxy skips the deny lines under `auth none`.

rm -f /usr/local/3proxy/logs/3proxy.log*
mkdir -p /usr/local/3proxy/conf
cat > /usr/local/3proxy/conf/3proxy.cfg << 'CONFIG'
config /usr/local/3proxy/conf/3proxy.cfg
timeouts 1 5 30 60 180 1800 15 60
$SOCKS5_USER
auth $SOCKS5_AUTH_TYPE
deny * * 0.0.0.0/8,10.0.0.0/8,100.64.0.0/10,127.0.0.0/8,169.254.0.0/16,172.16.0.0/12,192.0.0.0/24,192.168.0.0/16,198.18.0.0/15,224.0.0.0/4,240.0.0.0/4
deny * * ::/128,::1/128,::ffff:0:0/96,fc00::/7,fe80::/10,ff00::/8
allow *
socks -p$SOCKS5_PROXY_PORT
CONFIG
