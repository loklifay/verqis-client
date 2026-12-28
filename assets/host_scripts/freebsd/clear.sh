sudo -n awg-quick down /opt/amnezia/awg/awg0.conf > /dev/null 2>&1
sudo -n pfctl -a amnezia/awg -F rules > /dev/null 2>&1; sudo -n pfctl -a amnezia/awg -F nat > /dev/null 2>&1
if [ -L /usr/local/etc/amnezia/awg0.conf ]; then sudo -n rm -f /usr/local/etc/amnezia/awg0.conf; fi
sudo -n sysrc amnezia_interfaces-=awg0 > /dev/null 2>&1
if [ -z "$(sysrc -n amnezia_interfaces 2>/dev/null)" ]; then sudo -n sysrc amnezia_enable=NO > /dev/null 2>&1; fi
sudo -n rm -rf /opt/amnezia
