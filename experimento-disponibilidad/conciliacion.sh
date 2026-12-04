#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
CORRIDA=${1:?nombre de la corrida}
: "${RDS_COTIZACION:?exporta RDS_COTIZACION=<endpoint de la RDS de cotizacion>}"
source "resultados/$CORRIDA-tiempos.txt"

PGSSLMODE=require psql -h "$RDS_COTIZACION" -U cotizacion -d cotizacion \
  -v corrida="$CORRIDA" -v inicio_falla="$inicio_falla" -v recuperacion="$recuperacion" \
  -f conciliacion.sql | tee "resultados/$CORRIDA-conciliacion.txt"