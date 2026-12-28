sudo sysctl -w net.ipv4.ip_forward=1
sudo iptables -C FORWARD -j DOCKER-USER 2> /dev/null || sudo iptables -A FORWARD -j DOCKER-USER
sudo iptables -C FORWARD -j DOCKER-ISOLATION-STAGE-1 2> /dev/null || sudo iptables -A FORWARD -j DOCKER-ISOLATION-STAGE-1
sudo iptables -C FORWARD -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2> /dev/null || sudo iptables -A FORWARD -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -C FORWARD -o docker0 -j DOCKER 2> /dev/null || sudo iptables -A FORWARD -o docker0 -j DOCKER
sudo iptables -C FORWARD -i docker0 ! -o docker0 -j ACCEPT 2> /dev/null || sudo iptables -A FORWARD -i docker0 ! -o docker0 -j ACCEPT
sudo iptables -C FORWARD -i docker0 -o docker0 -j ACCEPT 2> /dev/null || sudo iptables -A FORWARD -i docker0 -o docker0 -j ACCEPT
# Raised, never lowered. An unprivileged LXC refuses net.core.
[ "$(cat /proc/sys/net/netfilter/nf_conntrack_max 2> /dev/null || echo 0)" -lt 262144 ] && sudo sysctl -w net.netfilter.nf_conntrack_max=262144
[ "$(cat /proc/sys/net/core/rmem_max 2> /dev/null || echo 0)" -lt 67108864 ] && sudo sysctl -w net.core.rmem_max=67108864
[ "$(cat /proc/sys/net/core/wmem_max 2> /dev/null || echo 0)" -lt 67108864 ] && sudo sysctl -w net.core.wmem_max=67108864
