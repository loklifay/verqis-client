sudo docker run -d \
--restart always \
--log-driver none \
--privileged \
--cap-add=NET_ADMIN \
--ulimit nofile=51200:51200 \
-p $XRAY_SERVER_PORT:$XRAY_SERVER_PORT/tcp \
$XRAY_UDP_PUBLISH\
-v $CONTAINER_NAME-data:/opt/amnezia/xray \
--name $CONTAINER_NAME \
$CONTAINER_NAME
sudo docker network connect amnezia-dns-net $CONTAINER_NAME
sudo docker exec -i $CONTAINER_NAME sh -c "[ -c /dev/net/tun ] || { mkdir -p /dev/net && mknod /dev/net/tun c 10 200; }"
