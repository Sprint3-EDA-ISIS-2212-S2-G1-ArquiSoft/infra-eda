#!/bin/bash
# Corrida completa del experimento del ASR de deteccion de sondeo de alcance.
#
# Lanza CINCO procesos k6 a la vez, uno por certificado de cliente:
#   3 x legitimo (25 TPS cada uno = 75 TPS)   la carga que no se debe degradar
#   1 x ruido    (3 rechazos / 30 s)          prueba de falsos positivos
#   1 x atacante (5 req/s en ciclos)          el sondeo de alcance
#
# Un proceso por certificado porque k6 no elige de forma fiable entre varios
# tlsAuth cuando todos los nombres resuelven al mismo gateway (ver el
# encabezado de carga-antifraude.js).
#
# Uso:
#   ./correr.sh <nombre-corrida> <ip-gateway> [CICLOS] [DURACION_S]
#   ./correr.sh ataque-1 54.1.2.3
#   ./correr.sh base     54.1.2.3 0 120      # corrida base: sin atacante
#
# Antes de la primera corrida, subir la cuota de los tres legitimos (README §7):
# 75 TPS / 3 socios = 25 req/s cada uno, y la cuota por defecto es 10/s.
set -uo pipefail

NOMBRE=${1:?Uso: ./correr.sh <nombre> <ip-gateway> [CICLOS] [DURACION_S]}
IP=${2:?Falta la IP publica del gateway}
CICLOS=${3:-10}
# TTL_S tiene que coincidir con BLOQUEO_TTL_SEGUNDOS del .env de la EC2: es lo
# que el atacante espera entre ciclos. Si k6 espera menos, el socio sigue
# bloqueado y el ciclo se bloquea "tras 1 sondeo" sin medir nada.
TTL_S=${TTL_S:-60}
# Por defecto, lo que tarda el atacante en hacer sus ciclos, mas margen.
DURACION_S=${4:-$(( CICLOS * (TTL_S + 20) + 60 ))}
TPS_POR_SOCIO=${TPS_POR_SOCIO:-25}

K6=${K6:-k6}
command -v "$K6" >/dev/null || K6="docker run --rm -i --network host -v $PWD:/x -w /x grafana/k6:latest"

mkdir -p resultados
DESDE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "== corrida $NOMBRE · gateway $IP · ciclos $CICLOS · ${DURACION_S}s"
echo "== desde: $DESDE   (uselo en metricas.sh)"

pids=""
lanzar() { # lanzar <rol> <cert> <extra-env...>
  local rol=$1 cert=$2; shift 2
  $K6 run -e GATEWAY_IP="$IP" -e ROL="$rol" -e CERT="$cert" -e CORRIDA="$NOMBRE" \
    -e DURACION_S="$DURACION_S" -e TTL_S="$TTL_S" "$@" \
    --summary-export "resultados/$NOMBRE-$rol-$cert.json" carga-antifraude.js \
    > "resultados/$NOMBRE-$rol-$cert.log" 2>&1 &
  local pid=$!
  pids="$pids $pid"
  echo "   lanzado $rol ($cert) pid $pid"
}

for n in 1 2 3; do lanzar legitimo "legitimo-$n" -e TPS="$TPS_POR_SOCIO"; done
lanzar ruido legitimo-3
if [ "$CICLOS" -gt 0 ]; then
  lanzar atacante atacante -e CICLOS="$CICLOS"
else
  echo "   CICLOS=0: corrida BASE, sin atacante"
fi

fallos=0
for p in $pids; do wait "$p" || fallos=$((fallos+1)); done

echo
echo "== resultados en resultados/$NOMBRE-*.json y .log"
grep -hE 'BLOQUEADO|FALSO POSITIVO|NO se bloqueo|429 del rate' resultados/"$NOMBRE"-*.log || true
echo
echo "== umbrales k6: $([ $fallos -eq 0 ] && echo 'TODOS OK' || echo "$fallos proceso(s) con umbral cruzado - revisa los .log")"
echo "== ahora:  ./latencias.sh '$DESDE'   y   ./metricas.sh '$DESDE'"
