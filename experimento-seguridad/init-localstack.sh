#!/bin/bash
set -euo pipefail

TOPIC_ARN=$(awslocal sns create-topic --name "siniestros-SiniestroAprobado" --query TopicArn --output text)

for c in terceros auditoria inspeccion; do
  q="${c}--siniestros-SiniestroAprobado"
  DLQ_URL=$(awslocal sqs create-queue --queue-name "${q}-dlq" --query QueueUrl --output text)
  DLQ_ARN=$(awslocal sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
  printf '{"VisibilityTimeout":"60","RedrivePolicy":"{\\"deadLetterTargetArn\\":\\"%s\\",\\"maxReceiveCount\\":\\"5\\"}"}' "$DLQ_ARN" > /tmp/attrs.json
  Q_URL=$(awslocal sqs create-queue --queue-name "$q" --attributes file:///tmp/attrs.json --query QueueUrl --output text)
  Q_ARN=$(awslocal sqs get-queue-attributes --queue-url "$Q_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
  awslocal sns subscribe --topic-arn "$TOPIC_ARN" --protocol sqs --notification-endpoint "$Q_ARN" --attributes RawMessageDelivery=true >/dev/null
  echo "Cola lista: $Q_URL"
done
echo "Broker de seguridad listo: $TOPIC_ARN"
