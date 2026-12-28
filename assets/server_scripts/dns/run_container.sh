if sudo docker volume inspect amnezia-dns-data > /dev/null 2>&1 && ! sudo docker volume inspect verqis-dns-data > /dev/null 2>&1; then if sudo docker run --rm --entrypoint sh -v amnezia-dns-data:/from -v verqis-dns-data:/to $CONTAINER_NAME -c "cp -a /from/. /to/ && { [ ! -f /to/managed-rules/serve ] || sed -i 's#/opt/unbound/etc/unbound/amnezia/#/opt/unbound/etc/unbound/verqis/#g' /to/managed-rules/serve; }"; then sudo docker volume rm amnezia-dns-data > /dev/null 2>&1; else sudo docker volume rm verqis-dns-data > /dev/null 2>&1; fi; fi
sudo docker run -d \
--restart always \
--log-driver none \
--network amnezia-dns-net \
--ip 172.29.172.254 \
-v verqis-dns-data:/opt/unbound/etc/unbound/verqis \
--name $CONTAINER_NAME \
$CONTAINER_NAME
