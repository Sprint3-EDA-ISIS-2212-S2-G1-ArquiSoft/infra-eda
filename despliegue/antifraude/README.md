# Experimento del ASR QS-005 · detección de sondeo de alcance (Martin)

Una sola EC2 con todo el experimento. Pensado para AWS Academy Learner Lab
(`LabInstanceProfile`, sin roles IAM nuevos, sin KMS CMK, sin VPC endpoints).

```
                internet
                   │  443 (lo ÚNICO abierto)
                   ▼
   ┌───────────────────────────────── EC2 t3.large ────────────────────────────┐
   │  gateway (nginx mTLS)  ── round-robin ──▶ distribucion-1  distribucion-2 │
   │      CN → X-Socio-Id                          │     │        │     │     │
   │                              redis (compartido)◀────┘        │     │     │
   │                                   ▲  ventana: / blocklist:   │     │     │
   │                              antifraude ◀────────────────────┘     │     │
   │                                   │                                │     │
   │                        postgres-antifraude      6 mocks de vecinos ◀┘     │
   └──────────────────────────────────┬───────────────────────────────────────┘
                                      │ HTTPS 443 (instance profile)
                               SNS + SQS + DLQ reales
```

| Recurso | Por qué |
|---|---|
| `gateway` | mTLS y identidad del socio. **Es quien hace confiable el `socioId`** que cuenta Antifraude |
| `distribucion-1` / `-2` | dos réplicas: el ASR mide que el bloqueo valga en **todas** |
| `redis` | **compartido**: `ventana:<socioId>` (Antifraude) y `blocklist:<socioId>` (Distribución). Por eso el bloqueo vale en las dos réplicas sin propagar nada |
| `antifraude` + `postgres-antifraude` | detector e incidentes |
| 6 mocks | contratos reales de los vecinos: sin ellos el tráfico legítimo no da 2xx y la degradación no se puede medir |

> **Recortes frente al diseño completo** (declararlos en el informe): las 2
> réplicas son contenedores en una EC2, no 2 AZ detrás de un ALB; la BD es un
> contenedor, no una RDS cifrada con `rds.force_ssl`. Lo que el ASR mide
> (bloqueo propagado por el Redis compartido) no cambia. Sí se mantienen el
> mTLS, SSE-SQS, las DLQ y TLS hacia SNS/SQS.

---

## 1. Imágenes (desde el portátil, en la carpeta con los repos hermanos)

```bash
cd ~/solventa-eda
DOCKERHUB_USER=<tu-usuario> bash infra-eda/despliegue/publicar-imagenes-antifraude.sh
```
✔ `<tu-usuario>/ms-distribucion:antifraude` y `<tu-usuario>/ms-antifraude:antifraude` en Docker Hub.

## 2. Broker real (CloudShell del lab)

```bash
bash infra-eda/aws/02-broker-antifraude.sh | tee broker-antifraude.txt
```
✔ En SQS aparecen `antifraude--distribucion-AccesoRechazado`,
`distribucion--antifraude-ActorBloqueado` y sus `-dlq`.
**Guarda las 4 últimas líneas que imprime**: van al `.env` de la EC2.

> Los nombres de topic son globales por cuenta. Si el stack de originaciones
> (Ivonne) o el de seguridad de datos (Charlie) está arriba,
> `distribucion-AccesoRechazado` puede existir ya: `create-topic` lo reusa, que
> es lo correcto.

## 3. Certificados (portátil)

```bash
bash infra-eda/despliegue/gateway/certs/gen-certs.sh
```
✔ `ca.crt`, `server.{crt,key}`, `atacante.{crt,key}`, `legitimo-{1,2,3}.{crt,key}`,
`intruso.{crt,key}`. Nada de esto se versiona.

## 4. EC2

1. **EC2 → Launch instance**: Amazon Linux 2023, **t3.large** (2 vCPU / 8 GB;
   si el p95 de los legítimos sale limitado por CPU, **t3.xlarge**),
   key pair `vockey`, **IAM instance profile `LabInstanceProfile`**.
2. Security group: **443 desde 0.0.0.0/0** y **22 desde tu IP**. Nada más
   (el 3000 de las réplicas no se publica; Redis y Postgres solo en `127.0.0.1`).
3. **Advanced details → User data**: pega
   [`user-data.sh`](user-data.sh) cambiando `DOCKERHUB_USER` y las 4 líneas
   `CAMBIAR` del broker (paso 2).
4. Lanzar y anotar la **IP pública**.

El user data instala Docker, baja el compose del repo y **se queda esperando**
los certificados y los ARN: así el paso 5 puede llegar después del arranque.

## 5. Subir los certificados y arrancar

```bash
IP=<ip-publica>
cd infra-eda/despliegue/gateway/certs
scp -i ~/.ssh/labsuser.pem ca.crt server.crt server.key ec2-user@$IP:/opt/solventa/certs/
# si dejaste CAMBIAR en el .env, arréglalo ahora:
ssh -i ~/.ssh/labsuser.pem ec2-user@$IP 'sudo nano /opt/solventa/.env'
ssh -i ~/.ssh/labsuser.pem ec2-user@$IP \
  'cd /opt/solventa && sudo docker compose -f docker-compose.aws.yml ps'
```
✔ 12 contenedores `running`, `gateway` en `healthy`.

## 6. Verificación post-despliegue (desde el portátil)

```bash
IP=<ip-publica>; cd infra-eda/despliegue/gateway/certs
leg() { curl -s --cacert ca.crt --cert legitimo-1.crt --key legitimo-1.key --resolve localhost:443:$IP "$@"; }
at()  { curl -s --cacert ca.crt --cert atacante.crt   --key atacante.key   --resolve localhost:443:$IP "$@"; }

leg https://localhost/health                                   # gateway ok
curl -s --cacert ca.crt --resolve localhost:443:$IP https://localhost/health   # 403 mTLS
leg -o /dev/null -w '%{http_code}\n' -X POST https://localhost/cotizar \
  -H 'Content-Type: application/json' \
  -d '{"nombre":"C","documento":"2000000001","idProducto":"123e4567-e89b-12d3-a456-426614174000","aceptaOpenData":true}'   # 201

for i in $(seq 1 10); do at -o /dev/null -w '%{http_code} ' -H "X-Correlation-Id: humo-$i" \
  https://localhost/siniestros/poliza/POL-00$i; done; echo                     # 10 x 403
sleep 2; at https://localhost/cotizaciones/b0000000-0000-4000-8000-000000000001 # ACTOR_BLOQUEADO
```

Y dentro de la instancia:
```bash
sudo docker exec redis redis-cli --scan --pattern 'blocklist:*'
curl -s localhost:3008/incidentes | jq '.[0] | {socioId, conteoRechazos, correlationIds}'
cd /opt/solventa && sudo bash latencias.sh      # p95/p99 del bloqueo
```

## 7. Antes de cada corrida: cuotas de los legítimos

75 TPS entre 3 socios son 25 req/s cada uno, y la cuota por defecto es 10/s: sin
esto el rate limiter responde 429 y contamina la medida de degradación. El
atacante **se queda con la cuota por defecto** a propósito: sondea a 5 req/s,
por debajo, para que quede claro que no es el rate limiter el que lo frena.

```bash
for s in 123e4567-e89b-12d3-a456-426614174001 \
         00000000-0000-4000-8000-000000000001 \
         00000000-0000-4000-8000-000000000002; do
  sudo docker exec redis redis-cli HSET "cuota:$s" tps 30 rafaga 60
done
```

## 8. Apagar (costo del lab)

```bash
# entre sesiones: el lab para la instancia solo; los contenedores vuelven con
# restart: unless-stopped. La IP pública cambia.
# al terminar:
aws ec2 terminate-instances --instance-ids <id>
bash -c 'for q in antifraude--distribucion-AccesoRechazado distribucion--antifraude-ActorBloqueado; do
  aws sqs delete-queue --queue-url $(aws sqs get-queue-url --queue-name $q --query QueueUrl --output text)
  aws sqs delete-queue --queue-url $(aws sqs get-queue-url --queue-name $q-dlq --query QueueUrl --output text)
done'
aws sns delete-topic --topic-arn arn:aws:sns:us-east-1:<cuenta>:antifraude-ActorBloqueado
```
**Antes de borrar**: baja `resultados/*.json`, los logs y el volcado de `incidentes`.
