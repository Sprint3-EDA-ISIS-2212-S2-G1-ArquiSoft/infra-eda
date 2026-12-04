#!/bin/bash
# Consultas de verificacion del experimento contra la BD de antifraude.
# Uso: ./metricas.sh '2026-12-04T10:00:00Z'   (el "desde" que imprimio correr.sh)
set -uo pipefail
DESDE=${1:-1970-01-01}
docker exec -i postgres-antifraude psql -U antifraude -d antifraude \
  -v desde="'$DESDE'" -f - < "$(dirname "$0")/metricas-antifraude.sql"
