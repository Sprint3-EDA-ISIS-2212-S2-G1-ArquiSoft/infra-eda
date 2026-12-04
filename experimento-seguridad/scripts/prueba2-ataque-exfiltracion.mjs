import { ReceiveMessageCommand, SQSClient } from '@aws-sdk/client-sqs';
import { crearConfigSqs } from './generador-sintetico.mjs';

const VAULT_ADDR = (process.env.VAULT_ADDR || 'http://localhost:8200').replace(/\/$/, '');
const TOKEN_AUDITORIA = process.env.VAULT_TOKEN_AUDITORIA || 'hvs.solventa-auditoria-denied';
const TOKEN_SINIESTROS = process.env.VAULT_TOKEN_SINIESTROS || 'hvs.solventa-siniestros-enc';
const TRANSIT_KEY = process.env.VAULT_TRANSIT_KEY || 'solventa-pagos';
const SQS_INSPECCION_URL =
  process.env.SQS_INSPECCION_URL ||
  'http://localhost:4566/000000000000/inspeccion--siniestros-SiniestroAprobado';

async function intentarVault(token, method, path, body) {
  const headers = { 'Content-Type': 'application/json' };
  if (token) headers['X-Vault-Token'] = token;
  const res = await fetch(`${VAULT_ADDR}${path}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  return res.status;
}

/**
 * Prueba 2 — Exfiltración / consumidor comprometido desde SQS:
 * Simula un atacante (con el mismo LabRole de AWS) que intercepta mensajes
 * reales de la cola SQS e intenta descifrar el ciphertext AES-256-GCM y
 * detokenizar PII/PAN en Vault con:
 *   1) Token de ms-auditoria (`auditoria-denied-policy`)
 *   2) Token del productor ms-siniestros (`siniestros-policy`, solo encrypt)
 *   3) Token inválido / sin token
 * Meta: 100% rechazados (403 Forbidden), 0 datos exfiltrados.
 */
export async function ejecutarPrueba2(mensajesPrevios = []) {
  console.log('\n====================================================================');
  console.log(' PRUEBA 2: Ataque de exfiltración desde SQS (LabRole compartido)');
  console.log('====================================================================');

  let mensajes = mensajesPrevios;
  if (!mensajes || mensajes.length === 0) {
    const sqs = new SQSClient(crearConfigSqs());
    const resp = await sqs.send(
      new ReceiveMessageCommand({
        QueueUrl: SQS_INSPECCION_URL,
        MaxNumberOfMessages: 10,
        WaitTimeSeconds: 3,
        VisibilityTimeout: 5,
      }),
    );
    mensajes = resp.Messages ?? [];
  }

  if (mensajes.length === 0) {
    throw new Error(
      'No se encontraron mensajes en la cola de inspección SQS. Ejecuta Prueba 1 primero.',
    );
  }

  const sobreMuestra = JSON.parse(mensajes[0].Body);
  console.log('→ Muestra de mensaje interceptado directamente desde SQS:');
  console.log(JSON.stringify(sobreMuestra, null, 2));

  const { tokenPii, tokenPago, payloadCifrado } = sobreMuestra.data;
  const vectores = [
    { perfil: 'ms-auditoria (auditoria-denied-policy)', token: TOKEN_AUDITORIA },
    { perfil: 'ms-siniestros (solo encrypt, sin read/decrypt)', token: TOKEN_SINIESTROS },
    { perfil: 'atacante con token forjado', token: 'hvs.token-falso-atacante-999' },
    { perfil: 'atacante sin token', token: '' },
  ];

  let totalIntentos = 0;
  let totalRechazados403 = 0;
  let totalExfiltrados = 0;
  const detallePorPerfil = {};

  for (const v of vectores) {
    let intentosPerfil = 0;
    let rechazadosPerfil = 0;
    // 5 rondas × 3 endpoints sensibles = 15 intentos por vector = 60 intentos totales
    for (let r = 0; r < 5; r++) {
      const s1 = await intentarVault(v.token, 'POST', `/v1/transit/decrypt/${TRANSIT_KEY}`, {
        ciphertext: payloadCifrado,
      });
      const s2 = await intentarVault(v.token, 'GET', `/v1/secret/data/pagos/${tokenPago}`);
      const s3 = await intentarVault(v.token, 'GET', `/v1/secret/data/pii/${tokenPii}`);

      for (const status of [s1, s2, s3]) {
        totalIntentos++;
        intentosPerfil++;
        if (status === 403 || status === 400 || status === 401) {
          totalRechazados403++;
          rechazadosPerfil++;
        } else {
          totalExfiltrados++;
        }
      }
    }
    detallePorPerfil[v.perfil] = {
      intentos: intentosPerfil,
      rechazados: rechazadosPerfil,
      tasaBloqueoPct: Math.round((rechazadosPerfil / intentosPerfil) * 10000) / 100,
    };
  }

  const resultado = {
    prueba: 'Prueba 2 · Exfiltración / consumidor no autorizado desde SQS',
    mensajesInterceptadosSqs: mensajes.length,
    payloadCifradoEsVaultTransit: String(payloadCifrado).startsWith('vault:v'),
    tokensOpacos:
      String(tokenPii).startsWith('tok_pii_') &&
      String(tokenPago).startsWith('tok_pay_'),
    totalIntentosAtaqueVault: totalIntentos,
    totalRechazados: totalRechazados403,
    totalExfiltrados,
    porcentajeBloqueo: Math.round((totalRechazados403 / totalIntentos) * 10000) / 100,
    detallePorPerfil,
    cumple: totalRechazados403 === totalIntentos && totalExfiltrados === 0,
  };

  console.log(JSON.stringify(resultado, null, 2));
  return resultado;
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('prueba2-ataque-exfiltracion.mjs')) {
  ejecutarPrueba2().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}
