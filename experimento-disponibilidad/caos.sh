#!/bin/bash
set -euo pipefail
ACCION=${1:?tumbar|levantar}
MODO=${2:-eda}
REGION=${AWS_REGION:-us-east-1}

if [ "$MODO" = "sync" ]; then
  NOMBRE_EC2=solventa-cotizacion; CONTENEDOR=cotizacion
else
  NOMBRE_EC2=solventa-perfilamiento; CONTENEDOR=cotizacion-worker
fi

case "$ACCION" in
  tumbar)   CMD="docker kill $CONTENEDOR" ;;
  levantar) CMD="docker start $CONTENEDOR" ;;
  *) echo "Accion invalida: $ACCION"; exit 1 ;;
esac

IDS=$(aws ec2 describe-instances --region "$REGION" \
  --filters "Name=tag:Name,Values=$NOMBRE_EC2" "Name=instance-state-name,Values=running" \
  --query 'Reservations[].Instances[].InstanceId' --output text)
if [ -z "$IDS" ]; then
  echo "No hay instancias $NOMBRE_EC2 en ejecucion"; exit 1
fi

echo "$(date -u +%FT%T.%3NZ) $ACCION $CONTENEDOR en: $IDS"
aws ssm send-command --region "$REGION" \
  --document-name AWS-RunShellScript \
  --instance-ids $IDS \
  --parameters "commands=[\"$CMD\"]" \
  --query 'Command.CommandId' --output text