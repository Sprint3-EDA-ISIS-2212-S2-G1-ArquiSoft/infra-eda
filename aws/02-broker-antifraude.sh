#!/bin/bash
# Crea SOLO los dos topics del ASR de deteccion de sondeo de alcance (Martin,
# sprint 3) con sus colas, DLQ, SSE-SQS y politicas. Es aws/01-broker-aws.sh
# recortado a lo que usa mi experimento, para no crear los 11 topics del
# catalogo en una cuenta de lab donde solo corre esto.
#
#   bash infra-eda/aws/02-broker-antifraude.sh | tee broker-antifraude.txt
#
# Al final imprime las lineas listas para pegar en /opt/solventa/.env.
#
# OJO: los nombres de topic y cola son globales por cuenta. Si el stack de
# originaciones (Ivonne) o el de seguridad de datos (Charlie) esta arriba en la
# misma cuenta, distribucion-AccesoRechazado ya puede existir: create-topic es
# idempotente y lo reusa, que es lo correcto.
set -euo pipefail
REGION=${AWS_REGION:-us-east-1}
export AWS_DEFAULT_REGION=$REGION

SUBS="
distribucion-AccesoRechazado:antifraude
antifraude-ActorBloqueado:distribucion
"

declare -a ENV_LINEAS=()

for line in $SUBS; do
  topic=${line%%:*}; consumers=${line#*:}
  TOPIC_ARN=$(aws sns create-topic --name "$topic" --query TopicArn --output text)
  echo "TOPIC $topic = $TOPIC_ARN"
  for c in ${consumers//,/ }; do
    q="$c--$topic"
    # SSE-SQS (SqsManagedSseEnabled) en la cola Y en la DLQ: cifrado en reposo
    # sin KMS CMK, que el Learner Lab no permite crear.
    DLQ_URL=$(aws sqs create-queue --queue-name "$q-dlq" --attributes SqsManagedSseEnabled=true --query QueueUrl --output text)
    DLQ_ARN=$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
    Q_URL=$(aws sqs create-queue --queue-name "$q" --attributes SqsManagedSseEnabled=true --query QueueUrl --output text)
    Q_ARN=$(aws sqs get-queue-attributes --queue-url "$Q_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)

    # Sin esta politica la suscripcion existe pero los mensajes nunca llegan.
    # La condicion por SourceArn deja escribir SOLO a este topic.
    POLICY=$(cat <<EOF
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"sns.amazonaws.com"},"Action":"sqs:SendMessage","Resource":"$Q_ARN","Condition":{"ArnEquals":{"aws:SourceArn":"$TOPIC_ARN"}}}]}
EOF
)
    REDRIVE="{\"deadLetterTargetArn\":\"$DLQ_ARN\",\"maxReceiveCount\":\"5\"}"
    python3 - "$Q_URL" "$POLICY" "$REDRIVE" > /tmp/attrs-antifraude.json <<'PY'
import json, sys
print(json.dumps({"Policy": sys.argv[2], "RedrivePolicy": sys.argv[3], "VisibilityTimeout": "60", "SqsManagedSseEnabled": "true"}))
PY
    aws sqs set-queue-attributes --queue-url "$Q_URL" --attributes file:///tmp/attrs-antifraude.json
    aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol sqs --notification-endpoint "$Q_ARN" \
      --attributes RawMessageDelivery=true > /dev/null
    echo "  COLA $q = $Q_URL"

    case "$q" in
      antifraude--distribucion-AccesoRechazado) ENV_LINEAS+=("SQS_COLA_RECHAZOS_URL=$Q_URL");;
      distribucion--antifraude-ActorBloqueado)  ENV_LINEAS+=("SQS_COLA_BLOQUEOS_URL=$Q_URL");;
    esac
  done
  case "$topic" in
    distribucion-AccesoRechazado) ENV_LINEAS+=("SNS_TOPIC_ACCESO_RECHAZADO_ARN=$TOPIC_ARN");;
    antifraude-ActorBloqueado)    ENV_LINEAS+=("SNS_TOPIC_ACTOR_BLOQUEADO_ARN=$TOPIC_ARN");;
  esac
done

echo
echo "===== Pegar en /opt/solventa/.env de la EC2 ====="
printf '%s\n' "${ENV_LINEAS[@]}"
echo "================================================"
