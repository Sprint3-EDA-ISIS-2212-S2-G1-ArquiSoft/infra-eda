import { writeFileSync } from 'node:fs';
import { ejecutarPrueba1 } from './prueba1-operacion-pci.mjs';
import { ejecutarPrueba2 } from './prueba2-ataque-exfiltracion.mjs';
import { ejecutarPrueba3 } from './prueba3-fuga-dlp.mjs';

async function main() {
  const iniciadoEn = new Date().toISOString();
  console.log('####################################################################');
  console.log(' SOLVENTA · SPRINT 3 (EDA) · EXPERIMENTO DE SEGURIDAD (ASR CHARLIE)');
  console.log(` Inicio: ${iniciadoEn}`);
  console.log('####################################################################');

  const { resultado: p1, mensajesBroker } = await ejecutarPrueba1();
  const p2 = await ejecutarPrueba2(mensajesBroker);
  const p3 = await ejecutarPrueba3();

  const resumen = {
    iniciadoEn,
    finalizadoEn: new Date().toISOString(),
    hipotesisCumplida: p1.cumple && p2.cumple && p3.cumple,
    prueba1: p1,
    prueba2: p2,
    prueba3: p3,
  };

  const rutaSalida = process.env.RESULTADOS_PATH || 'resultados-experimento-seguridad.json';
  writeFileSync(rutaSalida, JSON.stringify(resumen, null, 2), 'utf8');

  console.log('\n====================================================================');
  console.log(' RESUMEN EJECUTIVO DEL EXPERIMENTO');
  console.log('====================================================================');
  console.table([
    {
      Prueba: '1. Operación PCI + Cifrado',
      Metrica: `${p1.desembolsosCompletados}/${p1.totalEsperados} desembolsos | ${p1.fugasPiiPanEnClaro.total} fugas | Vault p95=${p1.latenciaVaultMs.siniestrosTokenizeEncrypt.p95Ms}ms/${p1.latenciaVaultMs.tercerosDecryptDetokenize.p95Ms}ms`,
      Cumple: p1.cumple ? 'SI' : 'NO',
    },
    {
      Prueba: '2. Ataque Exfiltración SQS',
      Metrica: `${p2.totalRechazados}/${p2.totalIntentosAtaqueVault} bloqueados (${p2.porcentajeBloqueo}%) | ${p2.totalExfiltrados} exfiltrados`,
      Cumple: p2.cumple ? 'SI' : 'NO',
    },
    {
      Prueba: '3. Fuga PII/PAN/CVV (DLP)',
      Metrica: `${p3.bloqueadosDlp422}/${p3.totalIntentosFuga} bloqueados (${p3.porcentajeBloqueo}%) | +${p3.deltaEventosPublicadosSns} en SNS`,
      Cumple: p3.cumple ? 'SI' : 'NO',
    },
  ]);
  console.log(`Reporte completo guardado en: ${rutaSalida}`);
  console.log(`HIPÓTESIS CUMPLIDA: ${resumen.hipotesisCumplida ? 'SI' : 'NO'}`);

  if (!resumen.hipotesisCumplida) {
    process.exitCode = 1;
  }
}

main().catch((err) => {
  console.error('Error ejecutando experimento:', err);
  process.exit(1);
});
