import { randomUUID } from 'node:crypto';

/**
 * Calcula el digito de control Luhn para generar tarjetas SINTETICAS de prueba
 * (prefijo 411111, nunca datos reales).
 */
export function generarPanSinteticoLuhn(indice) {
  const cuerpo = '411111' + String(100000000 + indice).slice(-9); // 15 digitos
  let suma = 0;
  let alternar = true;
  for (let i = cuerpo.length - 1; i >= 0; i--) {
    let n = Number(cuerpo[i]);
    if (alternar) {
      n *= 2;
      if (n > 9) n -= 9;
    }
    suma += n;
    alternar = !alternar;
  }
  const check = (10 - (suma % 10)) % 10;
  return `${cuerpo}${check}`;
}

export function generarCasoSiniestro(indice) {
  const documento = `1098${String(100000 + indice).slice(-6)}`;
  const nombre = `Asegurado Prueba ${String(indice).padStart(4, '0')}`;
  const numeroTarjeta = generarPanSinteticoLuhn(indice);
  return {
    polizaId: 'a712e1ff-41ab-41fe-9137-a1e3b3807ce5',
    numeroPoliza: 'POL-001',
    descripcionEvento: `Indemnización siniestro sintético #${indice}`,
    montoIndemnizacion: String((150000 + (indice % 50) * 10000).toFixed(2)),
    nombreAsegurado: nombre,
    documentoAsegurado: documento,
    numeroTarjeta,
    correlationId: `exp-seg-${indice}-${randomUUID().slice(0, 8)}`,
  };
}

export function crearConfigSqs() {
  const endpoint = process.env.AWS_ENDPOINT_URL;
  return {
    region: process.env.AWS_REGION || 'us-east-1',
    ...(endpoint
      ? {
          endpoint,
          credentials: {
            accessKeyId: process.env.AWS_ACCESS_KEY_ID || 'test',
            secretAccessKey: process.env.AWS_SECRET_ACCESS_KEY || 'test',
          },
        }
      : {}),
  };
}
