# Solventa · Sprint 3 (EDA) · Infraestructura

## Repos
ms-identidad · ms-terceros · ms-suscripciones · ms-catalogo · ms-emision · ms-cotizacion · ms-auditoria · ms-siniestros · ms-distribucion

## Decisiones (ver docs/adr)
- Broker: Amazon SNS (un topic por evento) + SQS (una cola por suscriptor) + DLQ (maxReceiveCount = 5). No usamos Kafka.
- Suscripciones → Emisión sigue SÍNCRONO (decisión + emisión p95 ≤ 1,5 s). Emisión publica PolizaEmitida al final.
- At-least-once: outbox en el productor + idempotencia por eventId en el consumidor.
- Sobre del evento: eventId, type, version, occurredAt, producer, correlationId, actor, data.

## Levantar el broker local
cd localstack && docker compose up -d
Endpoint: http://localhost:4566 · región us-east-1 · colas: <consumidor>--<topic>, DLQ: <cola>-dlq

## Catálogo de eventos
Ver contracts/events/catalogo-eventos.md

## ASR de escalabilidad · originación hipotecaria (sprint 3)

Flujo: `POST /originaciones` (ms-distribucion) → SNS `distribucion-CreditoOriginado`
→ SQS `cotizacion--distribucion-CreditoOriginado` → worker de perfilamiento
(ms-cotizacion, `MODE=worker`) → SNS `cotizacion-OfertaVidaHipotecarioGenerada`
→ SQS `distribucion--cotizacion-OfertaVidaHipotecarioGenerada` → la originación
queda `OFERTA_LISTA` (`GET /originaciones/{id}`).

Tácticas y dónde están:
| Táctica | Implementación |
|---|---|
| Cola como amortiguador | `POST /originaciones` publica y responde 202 (`ms-distribucion/src/originaciones`) |
| Contrapresión | `SQS_CONCURRENCIA` x `SQS_MAX_MENSAJES` mensajes en vuelo por worker (`src/eventos/consumidor-sqs.ts`) |
| Consumidores competidores | N instancias `MODE=worker` sobre la misma cola (`asg-perfilamiento`) |
| Separación de cargas | worker en su propio ASG, pool de BD propio (`DB_POOL_MAX=3`) |

Garantías: 202 solo con `MessageId` de SNS; borrado del mensaje SQS solo
después de guardar y publicar; `event_id`/`originacion_id` únicos en
`ofertas_vida_hipotecario`; re-publicación con `eventId` estable; DLQ tras 5
intentos.

> Nota frente a la decisión de outbox: Distribución no tiene base relacional,
> así que en vez de outbox responde 202 solo cuando SNS confirmó. Si SNS falla,
> deshace el registro en Redis y responde 503 (el banco reintenta con la misma
> `referenciaCredito`, que es idempotente). Ninguna originación aceptada queda
> fuera del broker.

Línea base: `ORIGINACION_MODO=sync` en Distribución llama a
`POST /perfilamientos` de Cotización y espera la oferta.

- Local: `experimento/docker-compose.yml` (repos como carpetas hermanas).
- AWS: `aws/01-broker-aws.sh` crea topics, colas, DLQ y políticas.
- Métricas: `experimento/metricas.sql` (lag p50/p95/p99, duplicados, reparto por worker).
