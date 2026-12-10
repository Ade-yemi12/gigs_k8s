#!/bin/bash
# Usage : HUB=<compte-docker-hub> ./docker/build-push.sh [version]
set -euo pipefail
: "${HUB:?Définir HUB (compte Docker Hub)}"
V=${1:-1.0.0}
cd "$(dirname "$0")/../src"

build() {   # nom, Dockerfile, contexte
  docker build -f "$2" -t "$HUB/gigs:$1-$V" "$3"
  docker push "$HUB/gigs:$1-$V"
}

build web            Web/Dockerfile                     .
build applicants-api Services/Applicants.Api/Dockerfile .
build jobs-api       Services/Jobs.Api/Dockerfile       .
build identity-api   Services/Identity.Api/Dockerfile   .
build sql-data       Database/Dockerfile                Database
