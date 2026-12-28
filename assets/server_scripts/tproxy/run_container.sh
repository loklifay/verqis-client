sudo docker run -d \
--restart always \
--log-driver none \
-p $TPROXY_HTTP_PORT:80/tcp \
-p $TPROXY_HTTPS_PORT:443/tcp \
-v amnezia-tproxy-data:/data \
--name $CONTAINER_NAME \
$CONTAINER_NAME
