#!/bin/bash
set -e
SUBS="
identidad-ConsentimientoRevocado:cotizacion,suscripciones,auditoria
catalogo-ProductoActualizado:cotizacion,distribucion
suscripciones-SuscripcionAprobada:auditoria
suscripciones-SuscripcionRechazada:distribucion,auditoria
emision-PolizaEmitida:distribucion,siniestros,auditoria
terceros-EventoParametricoDetectado:siniestros
siniestros-SiniestroAprobado:distribucion,terceros,auditoria
distribucion-AccesoRechazado:auditoria,antifraude
distribucion-CreditoOriginado:cotizacion,auditoria
cotizacion-OfertaVidaHipotecarioGenerada:distribucion,auditoria
antifraude-ActorBloqueado:distribucion
"
for line in $SUBS; do
  topic=${line%%:*}; consumers=${line#*:}
  TOPIC_ARN=$(awslocal sns create-topic --name "$topic" --query TopicArn --output text)
  for c in ${consumers//,/ }; do
    q="$c--$topic"
    DLQ_URL=$(awslocal sqs create-queue --queue-name "$q-dlq" --query QueueUrl --output text)
    DLQ_ARN=$(awslocal sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
    # VisibilityTimeout 60 s: tiempo que un mensaje recibido queda oculto antes
    # de volver a entregarse si el consumidor no lo borra (fallo o worker caido).
    printf '{"VisibilityTimeout":"60","RedrivePolicy":"{\\"deadLetterTargetArn\\":\\"%s\\",\\"maxReceiveCount\\":\\"5\\"}"}' "$DLQ_ARN" > /tmp/attrs.json
    Q_URL=$(awslocal sqs create-queue --queue-name "$q" --attributes file:///tmp/attrs.json --query QueueUrl --output text)
    Q_ARN=$(awslocal sqs get-queue-attributes --queue-url "$Q_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
    awslocal sns subscribe --topic-arn "$TOPIC_ARN" --protocol sqs --notification-endpoint "$Q_ARN" --attributes RawMessageDelivery=true > /dev/null
  done
done
echo "Broker listo"
