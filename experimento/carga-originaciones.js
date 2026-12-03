/**
 * Experimento del ASR de escalabilidad (sprint 3): originacion hipotecaria.
 *
 * Dos escenarios simultaneos contra Distribucion (ALB interno):
 *  1. cotizacion_online: POST /cotizar a ONLINE_TPS constantes (la carga que
 *     NO se debe degradar).
 *  2. originaciones: POST /originaciones con el perfil del escenario de
 *     calidad: BASE_TPS -> rampa -> PICO_TPS sostenido -> bajada -> BASE_TPS.
 *
 * Uso (en la EC2 de carga):
 *   k6 run -e DISTRIBUCION_URL=http://<alb-interno> -e CORRIDA=eda-1worker \
 *     --summary-export resultados/eda-1worker.json carga-originaciones.js
 *
 * Corta para probar:   -e BASE_S=20 -e RAMPA_S=10 -e PICO_S=30 -e BAJADA_S=10 -e COLA_S=20
 *
 * Las metricas del lado de eventos (lag p95, ofertas vs. aceptadas,
 * duplicados) salen de metricas.sql con el "desde" que imprime setup().
 */
import http from 'k6/http';
import exec from 'k6/execution';
import { check } from 'k6';
import { Counter } from 'k6/metrics';

const DISTRIBUCION_URL = __ENV.DISTRIBUCION_URL || 'http://localhost:3000';
const CORRIDA = __ENV.CORRIDA || 'corrida';
const PRODUCTO_ID = __ENV.PRODUCTO_ID || '123e4567-e89b-12d3-a456-426614174000';

const ONLINE_TPS = Number(__ENV.ONLINE_TPS || 50);
const BASE_TPS = Number(__ENV.BASE_TPS || 11);
const PICO_TPS = Number(__ENV.PICO_TPS || 33);
const BASE_S = Number(__ENV.BASE_S || 180);
const RAMPA_S = Number(__ENV.RAMPA_S || 60);
const PICO_S = Number(__ENV.PICO_S || 600);
const BAJADA_S = Number(__ENV.BAJADA_S || 120);
const COLA_S = Number(__ENV.COLA_S || 300);
const TOTAL_S = BASE_S + RAMPA_S + PICO_S + BAJADA_S + COLA_S;

// Los 50 socios de carga de socios.seed.json (tienen cotizar y originaciones).
const SOCIOS = Array.from(
  { length: 50 },
  (_, i) => `00000000-0000-4000-8000-0000000000${String(i + 1).padStart(2, '0')}`,
);

const aceptadas = new Counter('originaciones_aceptadas');
const rechazadas = new Counter('originaciones_rechazadas');

export const options = {
  scenarios: {
    cotizacion_online: {
      executor: 'constant-arrival-rate',
      rate: ONLINE_TPS,
      timeUnit: '1s',
      duration: `${TOTAL_S}s`,
      preAllocatedVUs: 50,
      maxVUs: 300,
      exec: 'cotizarOnline',
    },
    originaciones: {
      executor: 'ramping-arrival-rate',
      startRate: BASE_TPS,
      timeUnit: '1s',
      preAllocatedVUs: 30,
      maxVUs: 300,
      stages: [
        { target: BASE_TPS, duration: `${BASE_S}s` },
        { target: PICO_TPS, duration: `${RAMPA_S}s` },
        { target: PICO_TPS, duration: `${PICO_S}s` },
        { target: BASE_TPS, duration: `${BAJADA_S}s` },
        { target: BASE_TPS, duration: `${COLA_S}s` },
      ],
      exec: 'originar',
    },
  },
  thresholds: {
    // Medida del ASR sobre la cotizacion en linea, en cada fase.
    'http_req_duration{tipo:cotizacion_online}': ['p(95)<=250', 'p(99)<=500'],
    'http_req_duration{tipo:cotizacion_online,fase:pico}': ['p(95)<=250', 'p(99)<=500'],
    'checks{tipo:cotizacion_online}': ['rate>=0.99'],
    // Todas las originaciones deben quedar aceptadas (202).
    'checks{tipo:originacion}': ['rate>=0.999'],
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

function fase() {
  const t = (Date.now() - exec.scenario.startTime) / 1000;
  if (t < BASE_S) return 'base';
  if (t < BASE_S + RAMPA_S) return 'rampa';
  if (t < BASE_S + RAMPA_S + PICO_S) return 'pico';
  if (t < BASE_S + RAMPA_S + PICO_S + BAJADA_S) return 'bajada';
  return 'cola';
}

export function setup() {
  const desde = new Date().toISOString();
  console.log(
    `[${CORRIDA}] inicio ${desde} · online ${ONLINE_TPS} TPS · originaciones ${BASE_TPS}->${PICO_TPS} TPS · ${TOTAL_S}s`,
  );
  console.log(`[${CORRIDA}] metricas: psql ... -v desde="'${desde}'" -f metricas.sql`);
  return { desde };
}

export function cotizarOnline() {
  const f = fase();
  const n = exec.scenario.iterationInTest;
  const res = http.post(
    `${DISTRIBUCION_URL}/cotizar`,
    JSON.stringify({
      nombre: `Cliente ${n % 1000}`,
      documento: `20${String(n % 1000).padStart(8, '0')}`,
      idProducto: PRODUCTO_ID,
      aceptaOpenData: true,
    }),
    {
      headers: {
        'Content-Type': 'application/json',
        'X-Socio-Id': SOCIOS[n % SOCIOS.length],
      },
      tags: { tipo: 'cotizacion_online', fase: f },
      timeout: '5s',
    },
  );
  check(res, { 'cotizacion 200/201': (r) => r.status === 200 || r.status === 201 }, {
    tipo: 'cotizacion_online',
    fase: f,
  });
}

export function originar() {
  const f = fase();
  const n = exec.scenario.iterationInTest;
  const socio = SOCIOS[n % SOCIOS.length];
  const res = http.post(
    `${DISTRIBUCION_URL}/originaciones`,
    JSON.stringify({
      referenciaCredito: `${CORRIDA}-${n}`,
      documento: `30${String(n).padStart(8, '0')}`,
      montoCredito: 120000000 + (n % 100) * 1000000,
      plazoMeses: 120 + (n % 20) * 12,
      aceptaOpenData: true,
    }),
    {
      headers: { 'Content-Type': 'application/json', 'X-Socio-Id': socio },
      tags: { tipo: 'originacion', fase: f },
      timeout: '10s',
    },
  );
  // eda -> 202; sync (linea base) -> 200 con la oferta.
  const ok = check(res, { 'originacion aceptada (202/200)': (r) => r.status === 202 || r.status === 200 }, {
    tipo: 'originacion',
    fase: f,
  });
  if (ok) aceptadas.add(1, { fase: f });
  else rechazadas.add(1, { fase: f, status: String(res.status) });
}

export function teardown(data) {
  console.log(`[${CORRIDA}] fin. Corre metricas.sql con desde='${data.desde}' cuando la cola este vacia.`);
}
