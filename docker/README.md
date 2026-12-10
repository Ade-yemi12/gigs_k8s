# Images
Un seul dépôt privé Docker Hub `gigs`, un tag par application : `<compte>/gigs:<app>-<version>`.

    docker login -u <compte>
    HUB=<compte> ./docker/build-push.sh 1.0.0

Redis et RabbitMQ utilisent les images officielles.
