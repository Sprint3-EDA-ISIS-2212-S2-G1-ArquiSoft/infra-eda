import http from 'k6/http';
import exec from 'k6/execution';
import { check } from 'k6';
import { Counter } from 'k6/metrics';

const DISTRIBUCION_URL = __ENV.DISTRIBUCION_URL || 'http://localhost:3000';
const CORRIDA = __ENV.CORRIDA || 'disp';
const TASA_POR_HORA = Number(__ENV.TASA_POR_HORA || 20000);
const ANTES_S = Number(__ENV.ANTES_S || 600);
const FALLA_S = Number(__ENV.FALLA_S || 600);
const DESPUES_S = Number(__ENV.DESPUES_S || 600);
const TOTAL_S = ANTES_S + FALLA_S + DESPUES_S;

const SOCIOS = Array.from(
  { length: 50 },
  (_, i) => `00000000-0000-4000-8000-0000000000${String(i + 1).padStart(2, '0')}`,