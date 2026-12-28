#!/bin/bash
# A new key revokes every issued config, so each file is made only where it is blank.

umask 077
mkdir -p /opt/amnezia/xray

blank() {
  [ -z "$(tr -d '[:space:]' < "$1" 2> /dev/null)" ]
}

# Releases name the fields "Private key"/"Public key" or "PrivateKey"/"Password (PublicKey)".
field() {
  sed -n -E "s/^[[:space:]]*($1)[[:space:]]*:[[:space:]]*([^[:space:]]+).*$/\\2/p" | head -n 1
}

if blank /opt/amnezia/xray/xray_uuid.key; then
  uuid=$(xray uuid)
  [ -n "$uuid" ] && printf '%s\n' "$uuid" > /opt/amnezia/xray/xray_uuid.key
fi

if blank /opt/amnezia/xray/xray_short_id.key; then
  short_id=$(openssl rand -hex 8)
  [ -n "$short_id" ] && printf '%s\n' "$short_id" > /opt/amnezia/xray/xray_short_id.key
fi

if blank /opt/amnezia/xray/xray_private.key; then
  pair=$(xray x25519)
  private=$(printf '%s\n' "$pair" | field 'Private ?[Kk]ey')
  public=$(printf '%s\n' "$pair" | field 'Public ?[Kk]ey|Password[^:]*')
  if [ -n "$private" ] && [ -n "$public" ] &&
    printf '%s\n' "$private" > /opt/amnezia/xray/xray_private.key.new &&
    printf '%s\n' "$public" > /opt/amnezia/xray/xray_public.key.new &&
    mv -f /opt/amnezia/xray/xray_public.key.new /opt/amnezia/xray/xray_public.key &&
    mv -f /opt/amnezia/xray/xray_private.key.new /opt/amnezia/xray/xray_private.key; then
    :
  else
    rm -f /opt/amnezia/xray/xray_private.key.new /opt/amnezia/xray/xray_public.key.new
    echo verqis_xray_keygen=failed
  fi
elif blank /opt/amnezia/xray/xray_public.key; then
  private=$(tr -d '[:space:]' < /opt/amnezia/xray/xray_private.key)
  public=$(xray x25519 -i "$private" | field 'Public ?[Kk]ey|Password[^:]*')
  if [ -n "$public" ] &&
    printf '%s\n' "$public" > /opt/amnezia/xray/xray_public.key.new &&
    mv -f /opt/amnezia/xray/xray_public.key.new /opt/amnezia/xray/xray_public.key; then
    :
  else
    rm -f /opt/amnezia/xray/xray_public.key.new
    echo verqis_xray_keygen=failed
  fi
fi
