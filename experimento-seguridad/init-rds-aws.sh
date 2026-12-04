#!/bin/bash
# Crea las 3 BDs logicas aisladas (siniestros, terceros, auditoria) en RDS
# forzando TLS 1.2+ (PGSSLMODE=require) y ejecuta sus init.sql idempotentes.
set -euo pipefail

export PGHOST="${RDS_HOST:?Falta RDS_HOST}"
export PGUSER="${DB_USER:-solventa}"
export PGPASSWORD="${DB_PASSWORD:?Falta DB_PASSWORD}"
export PGSSLMODE=require

for db in siniestros terceros auditoria; do
  echo "==> Verificando BD $db en $PGHOST (SSL=require)..."
  psql -d postgres -tc "SELECT 1 FROM pg_database WHERE datname = '$db'" | grep -q 1 \
    || psql -d postgres -c "CREATE DATABASE $db;"
done

psql -d siniestros -f /sql/siniestros-init.sql
psql -d terceros   -f /sql/terceros-init.sql
psql -d auditoria  -f /sql/auditoria-init.sql

echo "Bases de datos de seguridad inicializadas correctamente sobre TLS."
