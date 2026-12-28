sudo docker stop $CONTAINER_NAME > /dev/null 2>&1
sudo docker rm -fv $CONTAINER_NAME > /dev/null 2>&1
sudo docker rmi $CONTAINER_NAME > /dev/null 2>&1
