#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
CORRIDA=${1:?nombre de la corrida}
MODO=${2:-eda}
ANTES_S=${ANTES_S:-600}
FALLA_S=${FALLA_S:-600}
DESPUES_S=${DESPUES_S:-600}
: "${DISTRIBUCION_URL:?exporta DISTRIBUCION_URL=http://<alb-interno>}"
mkdir -p resultados
TIEMPOS=resultados/$CORRIDA-tiempos.txt

./monitor-cola.sh "resultados/$CORRIDA-cola.csv" > /dev/null &
MONITOR=$!
trap 'kill $MONITOR 2>/dev/null || true' EXIT

echo "inicio_carga=$(date -u +%FT%T.%3NZ)" | tee "$TIEMPOS"
k6 run -e DISTRIBUCION_URL="$DISTRIBUCION_URL" -e CORRIDA="$CORRIDA" \
  -e ANTES_S="$ANTES_S" -e FALLA_S="$FALLA_S" -e DESPUES_S="$DESPUES_S" \
  --summary-export "resultados/$CORRIDA.json" carga-caos.js > "resultados/$CORRIDA.log" 2>&1 &
K6=$!

sleep "$ANTES_S"
echo "inicio_falla=$(date -u +%FT%T.%3NZ)" | tee -a "$TIEMPOS"
./caos.sh tumbar "$MODO"

sleep "$FALLA_S"
echo "recuperacion=$(date -u +%FT%T.%3NZ)" | tee -a "$TIEMPOS"
./caos.sh levantar "$MODO"

wait $K6 || true
echo "fin_carga=$(date -u +%FT%T.%3NZ)" | tee -a "$TIEMPOS"

if [ "$MODO" = "eda" ]; then
  echo "Esperando a que la cola de creditos quede en 0..."
  while true; do
    ULTIMA=$(tail -n 1 "resultados/$CORRIDA-cola.csv")
    VIS=$(echo "$ULTIMA" | cut -d, -f2); VUELO=$(echo "$ULTIMA" | cut -d, -f3)
    [ "$VIS" = "0" ] && [ "$VUELO" = "0" ] && break
    sleep 5
  done
  echo "cola_vacia=$(date -u +%FT%T.%3NZ)" | tee -a "$TIEMPOS"
fi

echo
grep -E "originaciones_(aceptadas|rechazadas)|checks" "resultados/$CORRIDA.log" || true
echo
echo "Conciliacion:  ./conciliacion.sh $CORRIDA"