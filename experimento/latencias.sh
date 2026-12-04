#!/bin/bash
# Latencia TOTAL del bloqueo = escritura de blocklist:<socioId> menos el
# occurredAt del rechazo n.º 10. Es LA medida del ASR (p95 <= 500 ms, p99 <= 1 s).
#
# Sale de la linea JSON "metrica":"bloqueo" que escribe bloqueos.consumer.ts de
# ms-distribucion. Se leen las DOS replicas: cualquiera de ellas puede ser la
# que consuma el evento (consumidores competidores), y las dos cuentan.
#
# Uso (en la EC2, o por SSH con  ssh ... 'bash -s' < latencias.sh):
#   ./latencias.sh                      # todas las lineas
#   ./latencias.sh '2026-12-04T10:00'   # solo desde esa marca
set -uo pipefail
DESDE=${1:-}

TMP=$(mktemp)
for c in distribucion-1 distribucion-2; do
  docker logs "$c" 2>&1 | grep -o '{"metrica":"bloqueo".*}' >> "$TMP" || true
done

if [ ! -s "$TMP" ]; then
  echo "No hay lineas de bloqueo todavia. Comprueba que el ataque corrio y que"
  echo "la cola distribucion--antifraude-ActorBloqueado recibio mensajes."
  rm -f "$TMP"; exit 1
fi

echo "== Latencia del bloqueo (ms): occurredAt del rechazo 10 -> blocklist en Redis"
jq -s --arg desde "$DESDE" '
  map(select($desde == "" or .escritoEn >= $desde))
  | sort_by(.latenciaMs)
  | . as $x
  | ($x | length) as $n
  | {
      n: $n,
      objetivo: "p95 <= 500 ms, p99 <= 1000 ms",
      p50: $x[(($n * 0.50) | floor)].latenciaMs,
      p95: $x[(($n * 0.95) | floor) | if . >= $n then $n - 1 else . end].latenciaMs,
      p99: $x[(($n * 0.99) | floor) | if . >= $n then $n - 1 else . end].latenciaMs,
      max: ($x | map(.latenciaMs) | max),
      min: ($x | map(.latenciaMs) | min),
      cumple_p95: ($x[(($n * 0.95) | floor) | if . >= $n then $n - 1 else . end].latenciaMs <= 500),
      cumple_p99: ($x[(($n * 0.99) | floor) | if . >= $n then $n - 1 else . end].latenciaMs <= 1000)
    }' "$TMP"

echo
echo "== Reparto por replica (cual consumio cada ActorBloqueado)"
jq -r '.replica' "$TMP" | sort | uniq -c

echo
echo "== Detalle por bloqueo"
jq -r '[.escritoEn, .socioId[0:8], .incidenteId[0:8], (.latenciaMs|tostring) + " ms", .replica] | @tsv' "$TMP"

rm -f "$TMP"
