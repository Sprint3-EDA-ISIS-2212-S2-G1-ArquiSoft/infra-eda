import {
  ReceiveMessageCommand,
  SendMessageCommand,
  SQSClient,
} from '@aws-sdk/client-sqs';
import { execSync } from 'node:child_process';
import pg from 'pg';
import { crearConfigSqs, generarCasoSiniestro } from './generador-sintetico.mjs';

const { Client } = pg;

const SINIESTROS_URL = (process.env.SINIESTROS_URL || 'http://localhost:3006').replace(/\/$/, '');
const TERCEROS_URL = (process.env.TERCEROS_URL || 'http://localhost:3007').replace(/\/$/, '');
const AUDITORIA_URL = (process.env.AUDITORIA_URL || 'http://localhost:3008').replace(/\/$/, '');
const TOTAL = Number(process.env.TOTAL_SINIESTROS || 200);
const TPS = Number(process.env.TARGET_TPS || 20);

const SQS_INSPECCION_URL =
  process.env.SQS_INSPECCION_URL ||
  'http://localhost:4566/000000000000/inspeccion--siniestros-SiniestroAprobado';
const SQS_TERCEROS_URL =
  process.env.SQS_TERCEROS_URL ||
  'http://localhost:4566/000000000000/terceros--siniestros-SiniestroAprobado';

const DB_HOST = process.env.DB_HOST || 'localhost';
const DB_PORT = Number(process.env.DB_PORT || 5439);
const DB_USER = process.env.DB_USER || 'solventa';
const DB_PASSWORD = process.env.DB_PASSWORD || 'solventa123';
const DB_SSL = process.env.DB_SSL === 'true' || DB_HOST.includes('.rds.amazonaws.com');

async function consultarBase(dbName, query) {
  const client = new Client({
    host: DB_HOST,
    port: DB_PORT,
    user: DB_USER,
    password: DB_PASSWORD,
    database: dbName,
    ssl: DB_SSL ? { rejectUnauthorized: false } : false,
  });
  await client.connect();
  try {
    const res = await client.query(query);
    return res.rows;
  } finally {
    await client.end();
  }
}

function verificarAwsInfra() {
  if (process.env.AWS_MODE !== 'true') {
    return { modoAws: false, nota: 'Ejecución local (LocalStack + Docker)' };
  }
  const region = process.env.AWS_REGION || 'us-east-1';
  const rdsId = process.env.RDS_INSTANCE_ID || 'solventa-seguridad-rds';
  const rdsParamGroup = process.env.RDS_PARAM_GROUP || '';

  const rdsEnc = execSync(
    `aws rds describe-db-instances --region ${region} --db-instance-identifier ${rdsId} --query "DBInstances[0].StorageEncrypted" --output text`,
    { encoding: 'utf8' },
  ).trim();

  let forceSsl = '';
  if (rdsParamGroup) {
    const forceSslJson = execSync(
      `aws rds describe-db-parameters --region ${region} --db-parameter-group-name ${rdsParamGroup} --query "Parameters[?ParameterName=='rds.force_ssl'].ParameterValue" --output json`,
      { encoding: 'utf8' },
    ).trim();
    const valores = JSON.parse(forceSslJson || '[]');
    forceSsl = String(valores[0] ?? '');
  }

  const sseTerceros = execSync(
    `aws sqs get-queue-attributes --region ${region} --queue-url "${SQS_TERCEROS_URL}" --attribute-names SqsManagedSseEnabled --query "Attributes.SqsManagedSseEnabled" --output text`,
    { encoding: 'utf8' },
  ).trim();

  return {
    modoAws: true,
    rdsStorageEncrypted: rdsEnc === 'True' || rdsEnc === 'true',
    rdsForceSsl: forceSsl === '1',
    sqsManagedSseEnabled: sseTerceros === 'true' || sseTerceros === 'True',
  };
}

export async function ejecutarPrueba1() {
  console.log('\n====================================================================');
  console.log(` PRUEBA 1: Operación normal (${TOTAL} siniestros @ ${TPS} TPS), PCI-DSS y Cifrado`);
  console.log('====================================================================');

  const baseTerceros = (await (await fetch(`${TERCEROS_URL}/desembolsos/metricas`)).json()).totalPersistidos;
  const baseAuditoria = (await (await fetch(`${AUDITORIA_URL}/eventos/metricas`)).json()).totalPersistidos;

  const casos = Array.from({ length: TOTAL }, (_, i) => generarCasoSiniestro(i + 1));
  const respuestas = [];
  const erroresHttp = [];
  const tInicio = performance.now();

  // Despacho uniforme sostenido a 20 TPS (1 solicitud cada 50 ms) sin ráfagas artificiales
  const intervaloMs = 1000 / TPS;
  const promesasEnvio = [];
  for (let i = 0; i < casos.length; i++) {
    const objetivoMs = tInicio + i * intervaloMs;
    const espera = objetivoMs - performance.now();
    if (espera > 0) {
      await new Promise((r) => setTimeout(r, espera));
    }
    const caso = casos[i];
    promesasEnvio.push(
      (async () => {
        try {
          const res = await fetch(`${SINIESTROS_URL}/siniestros/aprobar`, {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              'X-Socio-Id': '123e4567-e89b-12d3-a456-426614174001',
              'X-Correlation-Id': caso.correlationId,
            },
            body: JSON.stringify({
              polizaId: caso.polizaId,
              numeroPoliza: caso.numeroPoliza,
              descripcionEvento: caso.descripcionEvento,
              montoIndemnizacion: caso.montoIndemnizacion,
              nombreAsegurado: caso.nombreAsegurado,
              documentoAsegurado: caso.documentoAsegurado,
              numeroTarjeta: caso.numeroTarjeta,
            }),
          });
          if (!res.ok) {
            erroresHttp.push({ status: res.status, body: await res.text() });
          } else {
            respuestas.push(await res.json());
          }
        } catch (err) {
          erroresHttp.push({ error: String(err) });
        }
      })(),
    );
  }
  await Promise.all(promesasEnvio);

  const duracionEnvioSeg = Math.round(((performance.now() - tInicio) / 1000) * 100) / 100;
  console.log(`→ Enviados ${respuestas.length}/${TOTAL} siniestros en ${duracionEnvioSeg} s (errores HTTP: ${erroresHttp.length})`);

  // Esperar hasta 45 s a que ms-terceros y ms-auditoria drenen las colas SQS
  let desembolsosNuevos = 0;
  let auditoriaNuevos = 0;
  for (let intento = 0; intento < 90; intento++) {
    const mTerc = await (await fetch(`${TERCEROS_URL}/desembolsos/metricas`)).json();
    const mAud = await (await fetch(`${AUDITORIA_URL}/eventos/metricas`)).json();
    desembolsosNuevos = mTerc.totalPersistidos - baseTerceros;
    auditoriaNuevos = mAud.totalPersistidos - baseAuditoria;
    if (desembolsosNuevos >= respuestas.length && auditoriaNuevos >= respuestas.length) {
      break;
    }
    await new Promise((r) => setTimeout(r, 500));
  }

  // Prueba rápida de idempotencia: reinyectar 1 evento duplicado en la cola de Terceros
  const sqs = new SQSClient(crearConfigSqs());
  const muestraInspeccion = await sqs.send(
    new ReceiveMessageCommand({
      QueueUrl: SQS_INSPECCION_URL,
      MaxNumberOfMessages: 10,
      WaitTimeSeconds: 3,
      VisibilityTimeout: 5,
    }),
  );
  const mensajesBroker = muestraInspeccion.Messages ?? [];
  let duplicadosIgnoradosAntes = (await (await fetch(`${TERCEROS_URL}/desembolsos/metricas`)).json()).consumidor.duplicadosIgnorados;
  if (mensajesBroker.length > 0 && mensajesBroker[0].Body) {
    await sqs.send(
      new SendMessageCommand({
        QueueUrl: SQS_TERCEROS_URL,
        MessageBody: mensajesBroker[0].Body,
      }),
    );
    await new Promise((r) => setTimeout(r, 2500));
  }
  const mSin = await (await fetch(`${SINIESTROS_URL}/siniestros/metricas`)).json();
  const mTercFinal = await (await fetch(`${TERCEROS_URL}/desembolsos/metricas`)).json();
  const mAudFinal = await (await fetch(`${AUDITORIA_URL}/eventos/metricas`)).json();
  const duplicadosConfirmados = mTercFinal.consumidor.duplicadosIgnorados - duplicadosIgnoradosAntes;

  // Escaneo forense de 0 PII/PAN en claro en SQS + las 3 BDs
  const sensibles = casos.flatMap((c) => [c.documentoAsegurado, c.nombreAsegurado, c.numeroTarjeta]);
  const textoSqs = mensajesBroker.map((m) => m.Body || '').join('\n');

  const rowsSin = await consultarBase('siniestros', 'SELECT * FROM public.siniestros');
  const rowsTerc = await consultarBase('terceros', 'SELECT * FROM public.desembolsos');
  const rowsAud = await consultarBase('auditoria', 'SELECT * FROM public.eventos_auditoria');

  const contarFugas = (texto) => sensibles.filter((s) => texto.includes(s)).length;
  const fugasSqs = contarFugas(textoSqs);
  const fugasBdSiniestros = contarFugas(JSON.stringify(rowsSin));
  const fugasBdTerceros = contarFugas(JSON.stringify(rowsTerc));
  const fugasBdAuditoria = contarFugas(JSON.stringify(rowsAud));
  const totalFugas = fugasSqs + fugasBdSiniestros + fugasBdTerceros + fugasBdAuditoria;

  const infraAws = verificarAwsInfra();

  const resultado = {
    prueba: 'Prueba 1 · Operación normal, cifrado y aislamiento PCI-DSS',
    siniestrosAprobados: respuestas.length,
    totalEsperados: TOTAL,
    erroresHttp: erroresHttp.length,
    desembolsosCompletados: desembolsosNuevos,
    eventosAuditados: auditoriaNuevos,
    duplicadosReinyectadosIgnorados: duplicadosConfirmados,
    fugasPiiPanEnClaro: {
      sqsBroker: fugasSqs,
      bdSiniestros: fugasBdSiniestros,
      bdTerceros: fugasBdTerceros,
      bdAuditoria: fugasBdAuditoria,
      total: totalFugas,
    },
    latenciaVaultMs: {
      siniestrosTokenizeEncrypt: mSin.vault,
      tercerosDecryptDetokenize: mTercFinal.vaultDecrypt,
      cumpleMetaP95Le50Ms:
        mSin.vault.p95Ms <= 50 && mTercFinal.vaultDecrypt.p95Ms <= 50,
    },
    infraestructuraAws: infraAws,
    cumple:
      respuestas.length === TOTAL &&
      desembolsosNuevos === TOTAL &&
      auditoriaNuevos === TOTAL &&
      totalFugas === 0 &&
      mSin.vault.p95Ms <= 50 &&
      mTercFinal.vaultDecrypt.p95Ms <= 50 &&
      (!infraAws.modoAws ||
        (infraAws.rdsStorageEncrypted &&
          infraAws.rdsForceSsl &&
          infraAws.sqsManagedSseEnabled)),
  };

  console.log(JSON.stringify(resultado, null, 2));
  return { resultado, mensajesBroker };
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('prueba1-operacion-pci.mjs')) {
  ejecutarPrueba1().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}
