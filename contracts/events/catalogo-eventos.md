# Catálogo de eventos (SNS usa guion: dominio-Evento)

| Topic | Tipo | Publica | Se suscriben |
|---|---|---|---|
| identidad.ConsentimientoRevocado | ECST | Identidad | Cotización, Suscripciones, Auditoría |
| catalogo.ProductoActualizado | ECST | Catálogo | Cotización, Distribución |
| suscripciones.SuscripcionAprobada | ECST | Suscripciones | Auditoría |
| suscripciones.SuscripcionRechazada | notification | Suscripciones | Distribución, Auditoría |
| emision.PolizaEmitida | ECST | Emisión | Distribución, Siniestros, Auditoría |
| terceros.EventoParametricoDetectado | ECST | Terceros | Siniestros |
| siniestros.SiniestroAprobado | ECST | Siniestros | Distribución, Terceros, Auditoría |
| distribucion.AccesoRechazado | notification | Distribución | Auditoría |
| distribucion.CreditoOriginado | ECST | Distribución | Cotización, Auditoría |
| cotizacion.OfertaVidaHipotecarioGenerada | ECST | Cotización | Distribución, Auditoría |

## Sobre común

```json
{
  "eventId": "uuid",
  "type": "distribucion.CreditoOriginado",
  "version": 1,
  "occurredAt": "2026-12-03T13:00:00.000Z",
  "producer": "distribucion",
  "correlationId": "uuid",
  "actor": "<socioId>",
  "data": { }
}
```

## Journey: originación hipotecaria (ASR de escalabilidad, sprint 3)

### distribucion.CreditoOriginado · v1

Un banco aliado (socio) reportó la originación de un crédito de vivienda. Lo
publica `POST /originaciones` de Distribución antes de responder 202.

| Campo de `data` | Tipo | Nota |
|---|---|---|
| originacionId | uuid | Id que Distribución le devolvió al socio |
| socioId | uuid | Socio (banco) que originó el crédito |
| referenciaCredito | string | Id del crédito en el banco; clave de idempotencia por socio |
| documento | string | Documento del deudor (se usa para el score Open Data) |
| montoCredito | number | Saldo a asegurar (COP) |
| plazoMeses | int | Plazo del crédito |
| aceptaOpenData | boolean | Consentimiento para perfilar con Open Data |

### cotizacion.OfertaVidaHipotecarioGenerada · v1

El worker de perfilamiento de Cotización calculó la oferta de vida
hipotecario. `eventId` es estable por oferta: si el worker re-publica (porque
recibió de nuevo el CreditoOriginado), los consumidores lo deduplican.

| Campo de `data` | Tipo | Nota |
|---|---|---|
| ofertaId | uuid | |
| originacionId | uuid | |
| socioId | uuid | |
| primaMensual | string (numeric 14,2) | |
| sumaAsegurada | string (numeric 14,2) | |
| score | int | Score Open Data usado |
| origenScore | OPEN_DATA \| CACHE \| DEFECTO | |
| perfilDegradado | boolean | true si no se usó un score fresco de Open Data |
| originadaEn | ISO-8601 | occurredAt del CreditoOriginado |
| generadaEn | ISO-8601 | |

### Garantías

- At-least-once: Distribución responde 202 solo después de que SNS devuelve el
  `MessageId`; Cotización borra el mensaje de SQS solo después de guardar la
  oferta y publicar el evento de salida.
- Idempotencia: `ofertas_vida_hipotecario.event_id` y `originacion_id` son
  únicos; Distribución sobrescribe el estado (operación idempotente).
- Orden: no se requiere. Cada originación produce un solo CreditoOriginado y
  una sola oferta.
- DLQ: `maxReceiveCount = 5`, `VisibilityTimeout = 60 s`.

---

## Journey: aprobación y desembolso seguro de siniestros (ASR de seguridad · Charlie, sprint 3)

### siniestros.SiniestroAprobado · v1 (ECST tokenizado + AES-256-GCM)

Un siniestro fue aprobado en `POST /siniestros/aprobar` de `ms-siniestros`.
Antes de persistir en RDS o publicar en SNS, `ms-siniestros` tokeniza los datos
personales (`nombre`, `documento`) y financieros (`PAN`) en **HashiCorp Vault**
(KV v2), cifra el bloque sensible con **Vault Transit Engine (`AES-256-GCM96`)**
y pasa el evento por el **filtro DLP** (bloquea 100% de PII/PAN/CVV en claro).

| Campo de `data` | Tipo | Nota |
|---|---|---|
| siniestroId | uuid | Id del siniestro aprobado |
| polizaId | uuid | Id de la póliza amparada |
| numeroPoliza | string | Número de póliza (ej. `POL-001`) |
| montoIndemnizacion | string (numeric 12,2) | Monto a desembolsar (COP) |
| descripcionEvento | string | Descripción operativa no sensible |
| tokenPii | string (`tok_pii_*`) | Token opaco del titular custodiado en Vault KV |
| tokenPago | string (`tok_pay_*`) | Token opaco del medio de pago PCI en Vault KV |
| metodoPagoEnmascarado | string (`****-****-****-XXXX`) | Solo últimos 4 dígitos permitidos por PCI-DSS |
| payloadCifrado | string (`vault:v1:...`) | Ciphertext AES-256-GCM96 (Vault Transit); solo `ms-terceros` tiene política `decrypt` |
| aprobadoEn | ISO-8601 | Timestamp de aprobación |

### Garantías de seguridad y entrega

- **0 bytes de PII/PAN en claro** en SNS, SQS, DLQ, logs y bases de datos (`siniestros`, `terceros`, `auditoria`).
- **Mínimo privilegio en Vault:** `siniestros-policy` solo cifra/tokeniza; `terceros-pci-policy` solo descifra/detokeniza para ejecutar el desembolso PCI; `ms-auditoria` no tiene acceso a Vault (`403 Forbidden`).
- **Cifrado en tránsito y reposo:** TLS 1.2+ hacia SNS/SQS (HTTPS 443) y RDS (`rds.force_ssl=1`, `DB_SSL=true`); `StorageEncrypted=true` en RDS y `SSE-SQS` (`SqsManagedSseEnabled=true`) en colas y DLQ.
- **Compuerta DLP:** validación previa a SNS con algoritmo de Luhn + reglas de PII/CVV (`422 DLP_VIOLATION` ante cualquier fuga en claro).
- **Idempotencia y at-least-once:** `desembolsos.event_id` y `desembolsos.siniestro_id` únicos en `ms-terceros`; `eventos_auditoria.event_id` único en `ms-auditoria`; DLQ con `maxReceiveCount = 5`.
