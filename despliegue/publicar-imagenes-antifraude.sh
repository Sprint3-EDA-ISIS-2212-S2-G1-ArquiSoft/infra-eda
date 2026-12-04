#!/bin/bash
# Construye y sube a Docker Hub las imagenes del ASR de deteccion (tag
# "antifraude"). Mismo mecanismo que despliegue/publicar-imagenes.sh: nada se
# compila en la EC2, todo baja de Docker Hub.
#
# Correr desde la carpeta que contiene los repos como hermanos:
#   DOCKERHUB_USER=miusuario bash infra-eda/despliegue/publicar-imagenes-antifraude.sh
#
# --platform linux/amd64 es obligatorio desde un Mac con chip Apple: las t3.*
# son x86_64 y una imagen arm64 no arranca.
set -euo pipefail
: "${DOCKERHUB_USER:?Define DOCKERHUB_USER}"
TAG=${TAG:-antifraude}

docker login -u "$DOCKERHUB_USER"
for repo in ms-distribucion ms-antifraude; do
  imagen="$DOCKERHUB_USER/$repo:$TAG"
  echo "==> $imagen"
  docker build --platform linux/amd64 -t "$imagen" "$repo"
  docker push "$imagen"
done
echo "Listo. Usa :$TAG en docker-compose.aws.yml (variable TAG)."
