#!/bin/bash
# May run again in a network namespace that kept its rules, so every rule goes in once.

# A network card can take a UDP packet to cut up itself and lose it: cut here instead.
for card in eth0 eth1; do
  ethtool -K "$card" tx-udp-segmentation off > /dev/null 2>&1
done

if ip link show awg0 > /dev/null 2>&1; then
  awg-quick down /opt/amnezia/awg/awg0.conf > /dev/null 2>&1
fi

if [ -f /opt/amnezia/awg/awg0.conf ]; then
  mkdir -p /opt/verqis
  awg-quick up /opt/amnezia/awg/awg0.conf > /opt/verqis/startup.log 2>&1
fi

rule() {
  local table=$1
  shift
  iptables -t "$table" -C "$@" 2> /dev/null || iptables -t "$table" -A "$@"
}

rule filter INPUT -i awg0 -j ACCEPT
rule filter FORWARD -i awg0 -j ACCEPT
rule filter OUTPUT -o awg0 -j ACCEPT
rule filter FORWARD -i awg0 -o eth0 -s $AWG_SUBNET_IP/$WIREGUARD_SUBNET_CIDR -j ACCEPT
rule filter FORWARD -i awg0 -o eth1 -s $AWG_SUBNET_IP/$WIREGUARD_SUBNET_CIDR -j ACCEPT
rule filter FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# For senders that ignore ICMP.
mtu=$(cat /sys/class/net/awg0/mtu 2> /dev/null)
case "$mtu" in
  '' | *[!0-9]*) mtu=1420 ;;
esac
mss=$((mtu - 40))
iptables -t mangle -C FORWARD -i awg0 -p tcp --tcp-flags SYN,RST SYN -m tcpmss --mss $((mss + 1)):65535 -j TCPMSS --set-mss $mss 2> /dev/null ||
  iptables -t mangle -A FORWARD -i awg0 -p tcp --tcp-flags SYN,RST SYN -m tcpmss --mss $((mss + 1)):65535 -j TCPMSS --set-mss $mss

rule nat POSTROUTING -s $AWG_SUBNET_IP/$WIREGUARD_SUBNET_CIDR -o eth0 -j MASQUERADE
rule nat POSTROUTING -s $AWG_SUBNET_IP/$WIREGUARD_SUBNET_CIDR -o eth1 -j MASQUERADE

while true; do
  sleep 3600
done
