#!/bin/bash
set -uo pipefail
SALIDA=${1:?archivo CSV de salida}
REGION=${AWS_REGION:-us-east-1}
COLA=cotizacion--distribucion-CreditoOriginado

URL=$(aws sqs get-queue-url --region "$REGION" --queue-name "$COLA" --query QueueUrl --output text)
DLQ=$(aws sqs get-queue-url --region "$REGION" --queue-name "$COLA-dlq" --query QueueUrl --output text)

echo "ts,visibles,en_vuelo,dlq" > "$SALIDA"
while true; do
  read -r VIS VUELO < <(aws sqs get-queue-attributes --region "$REGION" --queue-url "$URL" \
    --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible \
    --query 'Attributes.[ApproximateNumberOfMessages,ApproximateNumberOfMessagesNotVisible]' --output text)
  DLQN=$(aws sqs get-queue-attributes --region "$REGION" --queue-url "$DLQ" \
    --attribute-names ApproximateNumberOfMessages --query 'Attributes.ApproximateNumberOfMessages' --output text)
  echo "$(date -u +%FT%T.%3NZ),$VIS,$VUELO,$DLQN" | tee -a "$SALIDA"
  sleep 5
done