sudo -n install -d -m 755 /usr/local/etc/amnezia
sudo -n ln -sfh /opt/amnezia/awg/awg0.conf /usr/local/etc/amnezia/awg0.conf
sudo -n sysrc amnezia_enable=YES > /dev/null
case " $(sysrc -n amnezia_interfaces 2>/dev/null) " in *" awg0 "*) ;; *) sudo -n sysrc amnezia_interfaces+=awg0 > /dev/null ;; esac
sudo -n kldload -n if_amn
sudo -n awg-quick down /opt/amnezia/awg/awg0.conf > /dev/null 2>&1; sudo -n sh -c 'mkdir -p /opt/verqis && awg-quick up /opt/amnezia/awg/awg0.conf > /opt/verqis/startup.log 2>&1'
