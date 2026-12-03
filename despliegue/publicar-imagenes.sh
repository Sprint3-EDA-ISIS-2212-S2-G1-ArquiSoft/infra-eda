#!/bin/bash
# Construye y sube a Docker Hub las imagenes del sprint 3 (tag "eda").
# Correr desde la carpeta que contiene los repos como hermanos:
#   DOCKERHUB_USER=miusuario bash infra-eda/despliegue/publicar-imagenes.sh
#
# Las instancias EC2 son x86_64 (t3.*). Si construyes desde un Mac con chip
# Apple, --platform linux/amd64 evita subir una imagen arm64 que no arranca.
set -euo pipefail
: "${DOCKERHUB_USER:?Define DOCKERHUB_USER}"
TAG=${TAG:-eda}

docker login -u "$DOCKERHUB_USER"
for repo in ms-distribucion ms-cotizacion; do
  imagen="$DOCKERHUB_USER/$repo:$TAG"
  echo "==> $imagen"
  docker build --platform linux/amd64 -t "$imagen" "$repo"
  docker push "$imagen"
done
echo "Listo. Usa :$TAG en asg-distribucion, asg-cotizacion y asg-perfilamiento."
