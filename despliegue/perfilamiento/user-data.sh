#!/bin/bash
# User data del launch template de asg-perfilamiento (Amazon Linux 2023).
#
# Antes de pegarlo en el launch template, reemplaza los valores marcados con
# CAMBIAR. El launch template debe usar el perfil de instancia
# LabInstanceProfile: es lo que le da permisos sobre SQS y SNS.
set -euxo pipefail

# --- Docker + compose plugin ---
dnf install -y docker
systemctl enable --now docker
mkdir -p /usr/local/lib/docker/cli-plugins
curl -sSL "https://github.com/docker/compose/releases/download/v2.29.7/docker-compose-linux-$(uname -m)" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

mkdir -p /opt/solventa && cd /opt/solventa

# --- Variables (CAMBIAR) ---
cat > .env <<'EOF'
DOCKERHUB_USER=CAMBIAR
TAG=eda
DB_HOST=CAMBIAR.us-east-1.rds.amazonaws.com
DB_PORT=5432
DB_USER=cotizacion
DB_PASSWORD=CAMBIAR
DB_NAME=cotizacion
DB_POOL_MAX=3
TERCEROS_URL=http://CAMBIAR_IP_SOPORTE:3007
REDIS_URL=redis://CAMBIAR_IP_REDIS_COTIZACION:6380
AWS_REGION=us-east-1
SQS_COLA_CREDITOS_URL=https://sqs.us-east-1.amazonaws.com/CAMBIAR_CUENTA/cotizacion--distribucion-CreditoOriginado
SNS_TOPIC_OFERTA_GENERADA_ARN=arn:aws:sns:us-east-1:CAMBIAR_CUENTA:cotizacion-OfertaVidaHipotecarioGenerada
SQS_CONCURRENCIA=4
SQS_MAX_MENSAJES=5
PERFILAMIENTO_COSTO_MS=40
EOF

# --- docker-compose.yml (copia de infra-eda/despliegue/perfilamiento) ---
cat > docker-compose.yml <<'EOF'
services:
  cotizacion-worker:
    image: ${DOCKERHUB_USER}/ms-cotizacion:${TAG:-eda}
    container_name: cotizacion-worker
    restart: unless-stopped
    environment:
      NODE_ENV: production
      PORT: 3000
      MODE: worker
      DB_HOST: ${DB_HOST}
      DB_PORT: ${DB_PORT:-5432}
      DB_USER: ${DB_USER:-cotizacion}
      DB_PASSWORD: ${DB_PASSWORD}
      DB_NAME: ${DB_NAME:-cotizacion}
      DB_SSL: "true"
      DB_SYNCHRONIZE: "false"
      DB_POOL_MAX: ${DB_POOL_MAX:-3}
      TERCEROS_URL: ${TERCEROS_URL}
      REDIS_URL: ${REDIS_URL}
      RESILIENCIA_HABILITADA: "true"
      TERCEROS_TIMEOUT_MS: ${TERCEROS_TIMEOUT_MS:-700}
      AWS_REGION: ${AWS_REGION:-us-east-1}
      SQS_COLA_CREDITOS_URL: ${SQS_COLA_CREDITOS_URL}
      SNS_TOPIC_OFERTA_GENERADA_ARN: ${SNS_TOPIC_OFERTA_GENERADA_ARN}
      SQS_CONCURRENCIA: ${SQS_CONCURRENCIA:-4}
      SQS_MAX_MENSAJES: ${SQS_MAX_MENSAJES:-5}
      PERFILAMIENTO_COSTO_MS: ${PERFILAMIENTO_COSTO_MS:-40}
      METRICAS_INTERVALO_S: "10"
    ports:
      - "3000:3000"
    logging:
      driver: json-file
      options: { max-size: "50m", max-file: "3" }
EOF

docker compose pull
docker compose up -d
