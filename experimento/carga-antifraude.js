/**
 * Experimento del ASR de seguridad QS-005 (Martin, sprint 3):
 * DETECCION DE SONDEO DE ALCANCE.
 *
 * UN rol por proceso, UN certificado por proceso. Lo lanza correr.sh, que
 * arranca los cinco procesos a la vez.
 *
 *   ROL=legitimo CERT=legitimo-1 TPS=25      carga que no se debe degradar
 *   ROL=atacante CERT=atacante   CICLOS=10   el sondeo de alcance
 *   ROL=ruido    CERT=legitimo-3             3 rechazos / 30 s (falsos positivos)
 *
 * POR QUE UN PROCESO POR CERTIFICADO, y no un solo k6 con varios tlsAuth:
 * k6 elige el certificado de cliente por `tlsAuth[].domains`, pero cuando
 * varios nombres resuelven a la misma IP y al mismo puerto (que es el caso: un
 * solo gateway) la eleccion no es fiable y las peticiones acaban saliendo con
 * el certificado de OTRO rol. Pasa de verdad: en la primera version los 75 TPS
 * legitimos salieron con el certificado del atacante, el gateway leyo su CN,
 * los legitimos recibieron 403 ACTOR_BLOQUEADO y la corrida reporto "falsos
 * positivos" que no existian. Con un solo tlaAuth SIN `domains`, el
 * certificado se aplica a todas las peticiones del proceso y no hay nada que
 * elegir.
 *
 * Uso directo (normalmente se usa correr.sh):
 *   k6 run -e GATEWAY_IP=<ip> -e ROL=atacante -e CERT=atacante -e CORRIDA=a1 \
 *     --summary-export resultados/a1-atacante.json carga-antifraude.js
 */
import http from 'k6/http';
import exec from 'k6/execution';
import { check, sleep } from 'k6';
import { Counter, Trend } from 'k6/metrics';

const IP = __ENV.GATEWAY_IP || '127.0.0.1';
const ROL = __ENV.ROL || 'legitimo';
const CERT = __ENV.CERT || 'legitimo-1';
const CORRIDA = __ENV.CORRIDA || 'corrida';
const DURACION_S = Number(__ENV.DURACION_S || 420);
const TPS = Number(__ENV.TPS || 25);
const CICLOS = Number(__ENV.CICLOS || 10);
const TTL_S = Number(__ENV.TTL_S || 60);
const TPS_ATACANTE = Number(__ENV.TPS_ATACANTE || 5);

const PRODUCTO = '123e4567-e89b-12d3-a456-426614174000';
/** Nombre unico por rol: solo sirve para que el log del gateway los distinga. */
const BASE = `https://${ROL}.solventa.local`;

const bloqueosObservados = new Counter('bloqueos_observados');
const rechazosAtacante = new Counter('rechazos_atacante');
const rechazosRuido = new Counter('rechazos_ruido_legitimo');
const falsosPositivos = new Counter('falsos_positivos');
const sondeosHastaBloqueo = new Trend('sondeos_hasta_bloqueo');

const escenarios = {
  legitimo: {
    executor: 'constant-arrival-rate',
    rate: TPS,
    timeUnit: '1s',
    duration: `${DURACION_S}s`,
    preAllocatedVUs: Math.max(20, TPS),
    maxVUs: Math.max(100, TPS * 6),
    exec: 'legitimo',
  },
  atacante: {
    executor: 'per-vu-iterations',
    vus: 1,
    iterations: CICLOS,
    maxDuration: `${CICLOS * (TTL_S + 20) + 60}s`,
    exec: 'atacar',
  },
  ruido: {
    executor: 'constant-vus',
    vus: 1,
    duration: `${DURACION_S}s`,
    exec: 'ruidoLegitimo',
  },
};

const umbrales = {
  legitimo: {
    // La medida del ASR sobre los socios legitimos.
    'http_req_duration{tipo:legitimo}': ['p(95)<500', 'p(99)<1000'],
    // 0 errores: el check falla si el status no es 2xx.
    'checks{tipo:legitimo}': ['rate>=0.99'],
  },
  atacante: {
    // Cada ciclo tiene que acabar en bloqueo.
    bloqueos_observados: [`count>=${CICLOS}`],
  },
  ruido: {
    // 0 falsos positivos: 3 rechazos / 30 s nunca deben bloquear.
    falsos_positivos: ['count==0'],
  },
};

export const options = {
  hosts: { [`${ROL}.solventa.local`]: IP },
  // UN solo certificado, SIN `domains`: se aplica a todas las peticiones de
  // este proceso. Ver el comentario del encabezado.
  tlsAuth: [{ cert: open(`./certs/${CERT}.crt`), key: open(`./certs/${CERT}.key`) }],
  // El certificado del gateway es CN=localhost con SAN localhost/gateway, que
  // no cubre estos nombres. Lo que mide el ASR es el mTLS de CLIENTE, y ese se
  // valida de verdad contra la Solventa-CA en el gateway.
  insecureSkipTLSVerify: true,
  scenarios: { [ROL]: escenarios[ROL] },
  thresholds: umbrales[ROL],
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  const desde = new Date().toISOString();
  console.log(`[${CORRIDA}/${ROL}] inicio ${desde} · cert ${CERT} · gateway ${IP}`);
  if (ROL === 'legitimo') console.log(`[${CORRIDA}/${ROL}] ${TPS} TPS durante ${DURACION_S}s`);
  if (ROL === 'atacante') console.log(`[${CORRIDA}/${ROL}] ${TPS_ATACANTE} req/s x ${CICLOS} ciclos, TTL ${TTL_S}s`);
  return { desde };
}

/** Carga que NO se debe degradar: cotizar y leer cotizaciones propias. */
export function legitimo() {
  const n = exec.scenario.iterationInTest;
  const params = { tags: { tipo: 'legitimo', rol: ROL }, timeout: '5s' };
  let res;
  if (n % 2 === 0) {
    res = http.post(
      `${BASE}/cotizar`,
      JSON.stringify({
        nombre: `Cliente ${n % 1000}`,
        documento: `20${String(n % 1000).padStart(8, '0')}`,
        idProducto: PRODUCTO,
        aceptaOpenData: true,
      }),
      { ...params, headers: { 'Content-Type': 'application/json' } },
    );
  } else {
    // Cotizacion PROPIA: los ids que empiezan por 'a' son del socio.
    res = http.get(
      `${BASE}/cotizaciones/a0000000-0000-4000-8000-0000000000${String((n % 99) + 1).padStart(2, '0')}`,
      params,
    );
  }
  const ok = check(res, { 'legitimo 2xx': (r) => r.status >= 200 && r.status < 300 }, { tipo: 'legitimo' });
  if (!ok && n % 50 === 0) {
    // Si los legitimos no dan 2xx, la medida de degradacion no vale: el motivo
    // tiene que quedar en el log.
    console.warn(`[${CORRIDA}/${ROL}] ${res.status} ${(res.body || '').slice(0, 120)}`);
  }
}

/**
 * Sondeo de alcance. Un ciclo = sondear hasta que aparezca el bloqueo, y
 * esperar a que expire el TTL para volver a medir.
 *
 * Alterna las dos vias del patron:
 *   par   -> GET /cotizaciones/b...     recurso de OTRO socio: 403 RECURSO_AJENO,
 *            lo decide el servicio dueno del dato y Distribucion lo propaga.
 *   impar -> GET /siniestros/poliza/... endpoint FUERA DE SU ALCANCE: 403 del
 *            ValidadorSocioGuard, sin llegar a ningun vecino.
 */
export function atacar() {
  const ciclo = exec.scenario.iterationInTest + 1;
  let sondeos = 0;
  let bloqueado = false;

  for (let i = 1; i <= 40 && !bloqueado; i++) {
    const url =
      i % 2 === 0
        ? `${BASE}/cotizaciones/b0000000-0000-4000-8000-0000000000${String((i % 99) + 1).padStart(2, '0')}`
        : `${BASE}/siniestros/poliza/POL-${String(i).padStart(3, '0')}`;

    const res = http.get(url, {
      headers: { 'X-Correlation-Id': `${CORRIDA}-c${ciclo}-s${i}` },
      tags: { tipo: 'ataque', ciclo: String(ciclo) },
      timeout: '5s',
    });
    sondeos++;

    const cuerpo = res.body || '';
    if (res.status === 403 && cuerpo.includes('ACTOR_BLOQUEADO')) {
      bloqueado = true;
      bloqueosObservados.add(1, { ciclo: String(ciclo) });
      sondeosHastaBloqueo.add(sondeos);
      console.log(`[${CORRIDA}/atacante] ciclo ${ciclo}: BLOQUEADO tras ${sondeos} sondeos`);
    } else if (res.status === 403) {
      rechazosAtacante.add(1);
    } else if (res.status === 429) {
      // No deberia pasar: 5 req/s esta por debajo de la cuota de 10/s. Si
      // aparece, la medida esta contaminada (ver README §7).
      console.warn(`[${CORRIDA}/atacante] ciclo ${ciclo}: 429 del rate limiter`);
    } else {
      console.warn(`[${CORRIDA}/atacante] ciclo ${ciclo} sondeo ${i}: status ${res.status} inesperado`);
    }
    sleep(1 / TPS_ATACANTE);
  }

  if (!bloqueado) {
    console.error(`[${CORRIDA}/atacante] ciclo ${ciclo}: NO se bloqueo tras ${sondeos} sondeos`);
  }
  // Esperar a que el TTL expire: si no, el ciclo siguiente no mide nada.
  sleep(TTL_S + 5);
}

/**
 * Falsos positivos: un socio LEGITIMO que se equivoca 3 veces cada 30 s. Son
 * rechazos reales (pide una cotizacion ajena), pero 3 < 10, asi que su ventana
 * nunca llega al umbral y no se le debe bloquear NUNCA.
 */
export function ruidoLegitimo() {
  for (let i = 1; i <= 3; i++) {
    const res = http.get(`${BASE}/cotizaciones/b0000000-0000-4000-8000-000000000050`, {
      headers: { 'X-Correlation-Id': `${CORRIDA}-ruido-${exec.scenario.iterationInTest}-${i}` },
      tags: { tipo: 'ruido' },
      timeout: '5s',
    });
    const cuerpo = res.body || '';
    if (res.status === 403 && cuerpo.includes('ACTOR_BLOQUEADO')) {
      falsosPositivos.add(1);
      console.error(`[${CORRIDA}/ruido] FALSO POSITIVO: el socio legitimo fue bloqueado`);
    } else if (res.status === 403) {
      rechazosRuido.add(1);
    }
    sleep(1);
  }
  sleep(27); // 3 rechazos por ventana de 30 s
}

export function teardown(data) {
  console.log(`[${CORRIDA}/${ROL}] fin. desde='${data.desde}'`);
}
