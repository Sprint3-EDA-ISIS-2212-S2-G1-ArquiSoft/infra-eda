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
