# Cambios en los nodos que ya existen (sprint 2 → sprint 3)

Los nodos de distribución y de cotización en línea se despliegan igual que en
el sprint 2: mismo docker-compose del repo paraguas y mismo user data. Solo
cambian **el tag de la imagen** (`:eda`) y **unas variables de entorno**. Copia
estas líneas en el `environment:` del servicio correspondiente.

`<cuenta>` es el id de 12 dígitos de la cuenta del Learner Lab
(`aws sts get-caller-identity --query Account --output text`). Los valores
exactos los imprime `aws/01-broker-aws.sh`.

Los launch templates de **asg-distribucion** y **asg-perfilamiento** deben
usar el perfil de instancia **LabInstanceProfile**: sin él, el SDK no tiene
credenciales para SNS/SQS. `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID` y
`AWS_SECRET_ACCESS_KEY` **no** se definen en AWS.

## asg-distribucion (servicio `distribucion`)

```yaml
      # ASR sprint 3: originacion hipotecaria por eventos
      ORIGINACION_MODO: ${ORIGINACION_MODO:-eda}   # sync = linea base
      AWS_REGION: us-east-1
      SNS_TOPIC_CREDITO_ORIGINADO_ARN: arn:aws:sns:us-east-1:<cuenta>:distribucion-CreditoOriginado
      SQS_COLA_OFERTAS_URL: https://sqs.us-east-1.amazonaws.com/<cuenta>/distribucion--cotizacion-OfertaVidaHipotecarioGenerada
      SQS_OFERTAS_CONCURRENCIA: "2"
```

Para pasar de `eda` a `sync` (línea base) no hace falta otra imagen: se cambia
`ORIGINACION_MODO` y se hace *instance refresh* del ASG (o
`docker compose up -d` en cada instancia).

## asg-cotizacion (servicio `cotizacion`, en línea)

```yaml
      MODE: api
      # Solo se usa en la linea base (POST /perfilamientos): costo de CPU
      # simulado, el MISMO valor que en el worker para que la comparacion sea justa.
      PERFILAMIENTO_COSTO_MS: "40"
      AWS_REGION: us-east-1
```

## RDS de cotización

`DB_SYNCHRONIZE=false` en AWS, así que la tabla nueva no se crea sola. Corre
el `init.sql` de nuevo: todo usa `IF NOT EXISTS` / `ON CONFLICT DO NOTHING`.

```bash
PGSSLMODE=require psql -h <endpoint-rds-cotizacion> -U cotizacion -d cotizacion \
  -f ms-cotizacion/database/init.sql
```

## Security groups

| Origen | Destino | Puerto |
|---|---|---|
| sg-perfilamiento | RDS de cotización | 5432 |
| sg-perfilamiento | nodo soporte (terceros) | 3007 |
| sg-perfilamiento | Redis de cotización | 6380 |
| sg-perfilamiento, sg-distribucion | Internet (SNS/SQS) | 443 saliente |

Si las EC2 están en subred pública con IP pública (como en el sprint 2), el
443 saliente ya funciona. Si estuvieran en subred privada sin NAT, harían
falta VPC endpoints de SNS y SQS.
