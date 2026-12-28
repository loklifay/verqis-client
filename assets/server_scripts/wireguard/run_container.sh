sudo docker run -d \
--restart always \
--log-driver none \
--privileged \
--cap-add=NET_ADMIN \
--cap-add=SYS_MODULE \
-v /lib/modules:/lib/modules \
--sysctl net.ipv4.conf.all.src_valid_mark=1 \
--sysctl net.ipv4.ip_forward=1 \
-p $WIREGUARD_SERVER_PORT:$WIREGUARD_SERVER_PORT/udp \
--name $CONTAINER_NAME \
$CONTAINER_NAME
sudo docker network connect amnezia-dns-net $CONTAINER_NAME
