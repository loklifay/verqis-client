sudo mkdir -p $DOCKERFILE_FOLDER
sudo chown "$(id -un):$(id -gn)" $DOCKERFILE_FOLDER
sudo docker network inspect amnezia-dns-net > /dev/null 2>&1 || sudo docker network create --driver bridge --subnet 172.29.172.0/24 --opt com.docker.network.bridge.name=amn0 amnezia-dns-net
