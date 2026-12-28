#!/bin/bash
# A second run must not revoke issued configs or drop the peers the client appended.

umask 077
mkdir -p /opt/amnezia/awg

blank() {
  [ -z "$(tr -d '[:space:]' < "$1" 2> /dev/null)" ]
}

if blank /opt/amnezia/awg/wireguard_server_private_key.key; then
  wg genkey > /opt/amnezia/awg/wireguard_server_private_key.key
fi
WIREGUARD_SERVER_PRIVATE_KEY=$(tr -d '[:space:]' < /opt/amnezia/awg/wireguard_server_private_key.key)

if blank /opt/amnezia/awg/wireguard_server_public_key.key; then
  printf '%s\n' "$WIREGUARD_SERVER_PRIVATE_KEY" | wg pubkey > /opt/amnezia/awg/wireguard_server_public_key.key
fi
WIREGUARD_SERVER_PUBLIC_KEY=$(tr -d '[:space:]' < /opt/amnezia/awg/wireguard_server_public_key.key)

if blank /opt/amnezia/awg/wireguard_psk.key; then
  wg genpsk > /opt/amnezia/awg/wireguard_psk.key
fi
WIREGUARD_PSK=$(tr -d '[:space:]' < /opt/amnezia/awg/wireguard_psk.key)

if [ -z "$WIREGUARD_SERVER_PRIVATE_KEY" ] || [ -z "$WIREGUARD_SERVER_PUBLIC_KEY" ] || [ -z "$WIREGUARD_PSK" ]; then
  echo "[!] ERROR: wg made no keys"
  exit 1
fi

# wg-quick cannot read I1-I5, so they stay commented for the client to read.
if blank /opt/amnezia/awg/wg0.conf; then
  {
    cat << INTERFACE
[Interface]
PrivateKey = $WIREGUARD_SERVER_PRIVATE_KEY
INTERFACE
    cat << 'PARAMETERS'
Address = $AWG_SUBNET_IP/$WIREGUARD_SUBNET_CIDR
ListenPort = $AWG_SERVER_PORT
Jc = $JUNK_PACKET_COUNT
Jmin = $JUNK_PACKET_MIN_SIZE
Jmax = $JUNK_PACKET_MAX_SIZE
S1 = $INIT_PACKET_JUNK_SIZE
S2 = $RESPONSE_PACKET_JUNK_SIZE
H1 = $INIT_PACKET_MAGIC_HEADER
H2 = $RESPONSE_PACKET_MAGIC_HEADER
H3 = $UNDERLOAD_PACKET_MAGIC_HEADER
H4 = $TRANSPORT_PACKET_MAGIC_HEADER
# I1 = $SPECIAL_JUNK_1
# I2 = $SPECIAL_JUNK_2
# I3 = $SPECIAL_JUNK_3
# I4 = $SPECIAL_JUNK_4
# I5 = $SPECIAL_JUNK_5
PARAMETERS
  } | sed -E '/^[[:space:]]*#?[[:space:]]*[A-Za-z0-9]+[[:space:]]*=[[:space:]]*$/d' > /opt/amnezia/awg/wg0.conf
fi
