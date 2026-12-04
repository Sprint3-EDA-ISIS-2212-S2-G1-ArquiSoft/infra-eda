#!/bin/bash
# User data de la EC2 unica del experimento del ASR de deteccion (Amazon Linux
# 2023). La instancia debe usar el perfil LabInstanceProfile: es lo que le da
# credenciales de SNS y SQS al SDK (por eso NO hay llaves en ningun .env).
#
# Deja todo listo menos dos cosas que llegan por scp desde el portatil:
#   /opt/solventa/certs/{ca.crt,server.crt,server.key}   (gen-certs.sh)
#   las lineas SNS/SQS de /opt/solventa/.env             (02-broker-antifraude.sh)
# Mientras falten, el compose espera: ver el bucle del final.
set -euxo pipefail

# --- Docker + compose plugin ---
dnf install -y docker jq
systemctl enable --now docker
mkdir -p /usr/local/lib/docker/cli-plugins
curl -sSL "https://github.com/docker/compose/releases/download/v2.29.7/docker-compose-linux-$(uname -m)" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

mkdir -p /opt/solventa/certs
cd /opt/solventa
chown -R ec2-user /opt/solventa

# --- Variables (CAMBIAR el usuario de Docker Hub y pegar las 4 lineas del broker) ---
cat > .env <<'EOF'
DOCKERHUB_USER=CAMBIAR
TAG=antifraude
AWS_REGION=us-east-1
DB_PASSWORD=antifraude
UMBRAL_RECHAZOS=10
VENTANA_SEGUNDOS=30
BLOQUEO_TTL_SEGUNDOS=60
ANTIFRAUDE_ENABLED=true
RATE_LIMIT_TPS=10
RATE_LIMIT_BURST=20
SNS_TOPIC_ACCESO_RECHAZADO_ARN=CAMBIAR
SNS_TOPIC_ACTOR_BLOQUEADO_ARN=CAMBIAR
SQS_COLA_RECHAZOS_URL=CAMBIAR
SQS_COLA_BLOQUEOS_URL=CAMBIAR
EOF

# --- Archivos del repo (docker-compose.aws.yml, nginx-antifraude.conf, init.sql) ---
# Se bajan del repo publico infra-eda para no pegarlos a mano aqui.
BASE=https://raw.githubusercontent.com/Sprint3-EDA-ISIS-2212-S2-G1-ArquiSoft/infra-eda/main
for f in docker-compose.aws.yml nginx-antifraude.conf init.sql; do
  curl -sSLo "/opt/solventa/$f" "$BASE/despliegue/antifraude/$f"
done
# Los seis mocks de los vecinos (contratos reales de ms-distribucion).
mkdir -p /opt/solventa/mocks
for f in server.js identidad.json catalogo.json cotizacion.json suscripciones.json siniestros.json auditoria.json; do
  curl -sSLo "/opt/solventa/mocks/$f" "$BASE/despliegue/antifraude/mocks/$f"
done
# Scripts de medicion del experimento.
for f in latencias.sh metricas.sh metricas-antifraude.sql; do
  curl -sSLo "/opt/solventa/$f" "$BASE/experimento/$f"
done
chmod +x /opt/solventa/latencias.sh /opt/solventa/metricas.sh

# --- Esperar los certificados y los ARN antes de levantar ---
# El gateway no arranca sin server.crt, y los servicios no sirven de nada sin
# las colas: asi el scp y el pegado del .env pueden llegar despues del boot.
until [ -f /opt/solventa/certs/server.crt ] && ! grep -q '=CAMBIAR' /opt/solventa/.env; do
  echo "esperando certificados en /opt/solventa/certs y los ARN en .env..."
  sleep 15
done

cd /opt/solventa
docker compose -f docker-compose.aws.yml pull
docker compose -f docker-compose.aws.yml up -d
docker compose -f docker-compose.aws.yml ps
echo "Experimento de antifraude arriba"
