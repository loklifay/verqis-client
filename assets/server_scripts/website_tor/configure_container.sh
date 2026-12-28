#!/bin/bash
# The whole output is the site's address.

attempt=0
while [ ! -s /var/lib/tor/hidden_service/hostname ] && [ "$attempt" -lt 60 ]; do
  sleep 1
  attempt=$((attempt + 1))
done
cat /var/lib/tor/hidden_service/hostname 2> /dev/null
