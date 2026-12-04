#!/bin/bash
# Crea en AWS real (Learner Lab) los mismos topics SNS, colas SQS y DLQ que
# localstack/init/01-broker.sh. Correr desde CloudShell o una máquina con las
# credenciales del lab:   bash aws/01-broker-aws.sh
#
# Diferencia con LocalStack: en AWS cada cola necesita una política que deje
# que el topic SNS le escriba; sin ella la suscripción existe pero los mensajes
# nunca llegan.
#
# Al final imprime los ARN y URL que van en las variables de entorno de los
# servicios.
set -euo pipefail
REGION=${AWS_REGION:-us-east-1}
export AWS_DEFAULT_REGION=$REGION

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
  TOPIC_ARN=$(aws sns create-topic --name "$topic" --query TopicArn --output text)
  echo "TOPIC $topic = $TOPIC_ARN"
  for c in ${consumers//,/ }; do
    q="$c--$topic"
    DLQ_URL=$(aws sqs create-queue --queue-name "$q-dlq" --attributes SqsManagedSseEnabled=true --query QueueUrl --output text)
    DLQ_ARN=$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
    Q_URL=$(aws sqs create-queue --queue-name "$q" --attributes SqsManagedSseEnabled=true --query QueueUrl --output text)
    Q_ARN=$(aws sqs get-queue-attributes --queue-url "$Q_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)

    POLICY=$(cat <<EOF
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"sns.amazonaws.com"},"Action":"sqs:SendMessage","Resource":"$Q_ARN","Condition":{"ArnEquals":{"aws:SourceArn":"$TOPIC_ARN"}}}]}
EOF
)
    REDRIVE="{\"deadLetterTargetArn\":\"$DLQ_ARN\",\"maxReceiveCount\":\"5\"}"
    # set-queue-attributes recibe un mapa de strings: se arma con python para
    # no pelear con el escape de comillas anidadas.
    python3 - "$Q_URL" "$POLICY" "$REDRIVE" > /tmp/attrs.json <<'PY'
import json, sys
print(json.dumps({"Policy": sys.argv[2], "RedrivePolicy": sys.argv[3], "VisibilityTimeout": "60", "SqsManagedSseEnabled": "true"}))
PY
    aws sqs set-queue-attributes --queue-url "$Q_URL" --attributes file:///tmp/attrs.json
    aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol sqs --notification-endpoint "$Q_ARN" \
      --attributes RawMessageDelivery=true > /dev/null
    echo "  COLA $q = $Q_URL"
  done
done
echo "Broker listo en $REGION"
