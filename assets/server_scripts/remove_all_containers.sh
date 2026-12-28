# Matched by name, so a container of the owner's own survives.
sudo docker ps -a --format '{{.Names}}' | grep -E '^(amnezia-((awg|awg2|awg-alt|wireguard|xray|ssxray|dns|torwebsite|mtproxy|telemt|tproxy|sftp|socks5proxy|ipsec|openvpn)(-pre-rebuild|-unfinished)?|patches)|verqis-(awg-alt(-pre-rebuild|-unfinished)?|patches))$' | while read -r name; do sudo docker stop "$name" > /dev/null 2>&1; sudo docker rm -fv "$name" > /dev/null; done
sudo docker images -a --format '{{.ID}} {{.Repository}}:{{.Tag}}' | grep -E 'amnezia|verqis-' | while read -r id reference; do sudo docker rmi "$reference" > /dev/null 2>&1 || sudo docker rmi "$id" > /dev/null; done
sudo docker volume ls -q | grep -E '^(amnezia|verqis)-' | while read -r volume; do sudo docker volume rm "$volume" > /dev/null; done
sudo docker network rm amnezia-dns-net > /dev/null 2>&1
sudo rm -rf /opt/amnezia /opt/verqis
