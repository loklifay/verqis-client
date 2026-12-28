if ! command -v sudo > /dev/null 2>&1; then env ASSUME_ALWAYS_YES=yes pkg install -y sudo; fi;\
sudo -n env ASSUME_ALWAYS_YES=yes pkg install -y amnezia-kmod amnezia-tools;\
if command -v awg-quick > /dev/null 2>&1; then echo "tools=installed"; fi;\
if sudo -n kldload -n if_amn; then echo "kmod=loaded"; fi
