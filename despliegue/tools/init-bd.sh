#!/bin/sh
# Inicializa las bases del experimento en RDS. Lo corre una vez el nodo infra
# (docker run --rm ... solventa-tools). Es idempotente: se puede repetir.
#
# Variables: DB_PASSWORD, RDS_COTIZACION_HOST, RDS_SOPORTE_HOST
set -eu

esperar() {
  echo "Esperando $1 ..."
  until pg_isready -h "$1" -p 5432 -q; do sleep 5; done
}

esperar "$RDS_COTIZACION_HOST"
esperar "$RDS_SOPORTE_HOST"

# --- RDS de cotizacion: la BD "cotizacion" la crea RDS; usuario maestro cotizacion.
echo "Aplicando esquema de cotizacion"
PGPASSWORD="$DB_PASSWORD" PGSSLMODE=require psql -v ON_ERROR_STOP=1 -q \
  -h "$RDS_COTIZACION_HOST" -U cotizacion -d cotizacion -f /sql/cotizacion.sql

# --- RDS de soporte: catalogo e identidad, usuario maestro solventa.
for bd in catalogo identidad; do
  existe=$(PGPASSWORD="$DB_PASSWORD" psql -h "$RDS_SOPORTE_HOST" -U solventa -d postgres -tAc \
    "SELECT 1 FROM pg_database WHERE datname = '$bd'")
  if [ "$existe" != "1" ]; then
    echo "Creando base $bd"
    PGPASSWORD="$DB_PASSWORD" psql -h "$RDS_SOPORTE_HOST" -U solventa -d postgres -c "CREATE DATABASE $bd"
  fi
  PGPASSWORD="$DB_PASSWORD" psql -h "$RDS_SOPORTE_HOST" -U solventa -d "$bd" -q \
    -c 'CREATE EXTENSION IF NOT EXISTS "uuid-ossp"'
  echo "Aplicando esquema de $bd"
  PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 -q -h "$RDS_SOPORTE_HOST" -U solventa -d "$bd" -f "/sql/$bd.sql"
done

echo "Bases listas"
