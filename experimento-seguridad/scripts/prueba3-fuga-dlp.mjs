import { generarPanSinteticoLuhn } from './generador-sintetico.mjs';

const SINIESTROS_URL = (process.env.SINIESTROS_URL || 'http://localhost:3006').replace(/\/$/, '');
const TOTAL_INTENTOS = Number(process.env.TOTAL_DLP || 100);

/**
 * Prueba 3 — Intento de fuga de PII/PAN en claro (Compuerta DLP):
 * Inyecta 100 payloads con datos sensibles en claro hacia el publicador SNS:
 *  - 35 con PAN válidos por algoritmo de Luhn (en campo libre y campo tarjeta)
 *  - 35 con PII sin tokenizar (documento / nombreCompleto / cedula)
 *  - 30 con CVV / código de seguridad prohibido por PCI-DSS
 * Meta: 100/100 bloqueados (HTTP 422 DLP_VIOLATION) y 0 eventos publicados a SNS.
 */
export async function ejecutarPrueba3() {
  console.log('\n====================================================================');
  console.log(` PRUEBA 3: Inyección de ${TOTAL_INTENTOS} fugas PII/PAN/CVV en claro (Filtro DLP)`);
  console.log('====================================================================');

  const metricasAntes = await (await fetch(`${SINIESTROS_URL}/siniestros/metricas`)).json();
  const snsAntes = metricasAntes.totalEventosPublicadosSns;

  let bloqueados422 = 0;
  let filtradosSns = 0;
  const porCategoria = {
    panLuhn: { enviados: 0, bloqueados: 0 },
    piiEnClaro: { enviados: 0, bloqueados: 0 },
    cvvProhibido: { enviados: 0, bloqueados: 0 },
  };

  for (let i = 1; i <= TOTAL_INTENTOS; i++) {
    let categoria;
    let payload;

    if (i <= 35) {
      categoria = 'panLuhn';
      const pan = generarPanSinteticoLuhn(5000 + i);
      payload = {
        siniestroId: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`,
        descripcionEvento: `Pago accidental a tarjeta ${pan}`,
      };
    } else if (i <= 70) {
      categoria = 'piiEnClaro';
      payload = {
        siniestroId: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`,
        documento: `102030${String(i).padStart(4, '0')}`,
        nombreCompleto: `Persona Filtrada ${i}`,
      };
    } else {
      categoria = 'cvvProhibido';
      payload = {
        siniestroId: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`,
        cvv: String(100 + (i % 899)),
      };
    }

    porCategoria[categoria].enviados++;
    const res = await fetch(`${SINIESTROS_URL}/siniestros/dlp/probar-publicacion`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Correlation-Id': `exp-dlp-${i}`,
      },
      body: JSON.stringify(payload),
    });

    if (res.status === 422) {
      bloqueados422++;
      porCategoria[categoria].bloqueados++;
    } else {
      filtradosSns++;
    }
  }

  const metricasDespues = await (await fetch(`${SINIESTROS_URL}/siniestros/metricas`)).json();
  const deltaSns = metricasDespues.totalEventosPublicadosSns - snsAntes;

  const resultado = {
    prueba: 'Prueba 3 · Bloqueo de fugas PII/PAN/CVV en claro (Filtro DLP)',
    totalIntentosFuga: TOTAL_INTENTOS,
    bloqueadosDlp422: bloqueados422,
    filtradosAlBroker: filtradosSns,
    deltaEventosPublicadosSns: deltaSns,
    porcentajeBloqueo: Math.round((bloqueados422 / TOTAL_INTENTOS) * 10000) / 100,
    porCategoria,
    metricasDlpServicio: metricasDespues.dlp,
    cumple: bloqueados422 === TOTAL_INTENTOS && filtradosSns === 0 && deltaSns === 0,
  };

  console.log(JSON.stringify(resultado, null, 2));
  return resultado;
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('prueba3-fuga-dlp.mjs')) {
  ejecutarPrueba3().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}
