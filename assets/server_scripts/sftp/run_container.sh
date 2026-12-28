sudo docker run -d \
--restart always \
--log-driver none \
-p $SFTP_PORT:22/tcp \
--name $CONTAINER_NAME \
$CONTAINER_NAME '$SFTP_USER:$SFTP_PASSWORD:::upload'
