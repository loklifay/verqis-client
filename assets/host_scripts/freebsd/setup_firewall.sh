sudo -n sysrc gateway_enable=YES > /dev/null
sudo -n sysctl net.inet.ip.forwarding=1 > /dev/null
if [ ! -f /etc/pf.conf ]; then \
  printf 'nat-anchor "amnezia/*"\nanchor "amnezia/*"\n' | sudo -n tee /etc/pf.conf > /dev/null; \
  if sudo -n pfctl -s info 2>/dev/null | grep -q 'Status: Enabled'; then sudo -n pfctl -f /etc/pf.conf; fi; \
fi
sudo -n sysrc pf_enable=YES > /dev/null
sudo -n pfctl -s info 2>/dev/null | grep -q 'Status: Enabled' || sudo -n service pf start
