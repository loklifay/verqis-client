#!/bin/bash
# A second run must not revoke issued configs or drop the peers the client appended.

umask 077
mkdir -p /opt/amnezia/wireguard

blank() {
  [ -z "$(tr -d '[:space:]' < "$1" 2> /dev/null)" ]
}

if blank /opt/amnezia/wireguard/wireguard_server_private_key.key; then
  wg genkey > /opt/amnezia/wireguard/wireguard_server_private_key.key
fi
WIREGUARD_SERVER_PRIVATE_KEY=$(tr -d '[:space:]' < /opt/amnezia/wireguard/wireguard_server_private_key.key)

if blank /opt/amnezia/wireguard/wireguard_server_public_key.key; then
  printf '%s\n' "$WIREGUARD_SERVER_PRIVATE_KEY" | wg pubkey > /opt/amnezia/wireguard/wireguard_server_public_key.key
fi
WIREGUARD_SERVER_PUBLIC_KEY=$(tr -d '[:space:]' < /opt/amnezia/wireguard/wireguard_server_public_key.key)

if blank /opt/amnezia/wireguard/wireguard_psk.key; then
  wg genpsk > /opt/amnezia/wireguard/wireguard_psk.key
fi
WIREGUARD_PSK=$(tr -d '[:space:]' < /opt/amnezia/wireguard/wireguard_psk.key)

if [ -z "$WIREGUARD_SERVER_PRIVATE_KEY" ] || [ -z "$WIREGUARD_SERVER_PUBLIC_KEY" ] || [ -z "$WIREGUARD_PSK" ]; then
  echo "[!] ERROR: wg made no keys"
  exit 1
fi

if blank /opt/amnezia/wireguard/wg0.conf; then
  cat > /opt/amnezia/wireguard/wg0.conf << CONFIG
[Interface]
PrivateKey = $WIREGUARD_SERVER_PRIVATE_KEY
Address = $WIREGUARD_SUBNET_IP/$WIREGUARD_SUBNET_CIDR
ListenPort = $WIREGUARD_SERVER_PORT
CONFIG
fi
