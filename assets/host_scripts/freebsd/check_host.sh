echo "release=$(freebsd-version -k 2>/dev/null || uname -r)";\
echo "machine=$(uname -m)";\
if [ -d /usr/local/opnsense ] || [ -f /etc/platform ]; then echo "appliance=yes"; fi;\
if kldstat -q -m ipfw; then echo "ipfw=on"; fi;\
if [ ! -f /etc/pf.conf ]; then echo "pf=none";\
elif grep -q '^nat-anchor "amnezia/\*"' /etc/pf.conf && grep -q '^anchor "amnezia/\*"' /etc/pf.conf; then echo "pf=ours";\
else echo "pf=foreign"; fi;\
if ifconfig awg0 > /dev/null 2>&1 || { [ -e /usr/local/etc/amnezia/awg0.conf ] && [ ! -L /usr/local/etc/amnezia/awg0.conf ]; }; then echo "interface=present"; fi
