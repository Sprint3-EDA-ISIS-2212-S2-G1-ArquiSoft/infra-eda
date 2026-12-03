# Despliegue en AWS · ASR de originación hipotecaria (sprint 3)

> **Desde cero:** usa [cloudformation/](cloudformation/README.md), que crea todo
> el experimento con una plantilla. Esta guía manual sirve para agregar el
> experimento a una infraestructura que ya exista (la del repo paraguas).

Orden recomendado. Cada paso dice cómo comprobar que quedó bien antes de
seguir.

## 0. Local primero
```bash
cd infra-eda/experimento && docker compose up -d --build --scale cotizacion-worker=2
k6 run -e BASE_S=20 -e RAMPA_S=10 -e PICO_S=30 -e BAJADA_S=10 -e COLA_S=20 carga-originaciones.js
psql -h localhost -p 5435 -U cotizacion -d cotizacion -f metricas.sql
```
✔ Todas las originaciones aceptadas tienen oferta y hay 0 duplicados.

## 1. Imágenes
```bash
DOCKERHUB_USER=<usuario> bash infra-eda/despliegue/publicar-imagenes.sh
```
✔ `<usuario>/ms-distribucion:eda` y `<usuario>/ms-cotizacion:eda` están en Docker Hub.

## 2. Broker (CloudShell del Learner Lab)
```bash
bash infra-eda/aws/01-broker-aws.sh | tee broker.txt
```
✔ En la consola de SQS aparecen `cotizacion--distribucion-CreditoOriginado`,
`distribucion--cotizacion-OfertaVidaHipotecarioGenerada` y sus `-dlq`.
Guarda `broker.txt`: los ARN y las URL van en las variables de entorno.

## 3. Tabla nueva en la RDS de cotización
```bash
PGSSLMODE=require psql -h <endpoint-rds-cotizacion> -U cotizacion -d cotizacion \
  -f ms-cotizacion/database/init.sql
```
✔ `\dt` muestra `ofertas_vida_hipotecario`.

## 4. Nodos existentes (distribución y cotización en línea)
Cambia el tag a `:eda` y agrega las variables de
[variables-nodos-existentes.md](variables-nodos-existentes.md). Verifica que el
launch template de asg-distribucion use **LabInstanceProfile**. Haz
*instance refresh* de los dos ASG.

✔ Desde la EC2 de carga:
```bash
curl -i -XPOST http://<alb-interno>/originaciones -H 'Content-Type: application/json' \
  -H 'X-Socio-Id: 123e4567-e89b-12d3-a456-426614174001' \
  -d '{"referenciaCredito":"PRUEBA-1","documento":"1020304050","montoCredito":250000000,"plazoMeses":240,"aceptaOpenData":true}'
```
responde `202`, y el mensaje aparece en la cola de cotización (todavía no hay
worker que lo consuma).

## 5. Nodo nuevo asg-perfilamiento
1. Security group `sg-perfilamiento`: salida 443 a Internet; entrada permitida
   desde él en la RDS de cotización (5432), terceros (3007) y el Redis de
   cotización (6380).
2. Launch template: Amazon Linux 2023, t3.small o t3.medium,
   **LabInstanceProfile**, `sg-perfilamiento`, user data =
   [perfilamiento/user-data.sh](perfilamiento/user-data.sh) con los `CAMBIAR`
   reemplazados.
3. ASG `asg-perfilamiento` con capacidad fija (mín = deseado = máx). Para las
   corridas se cambia a 1, 2 y 4. **No** se registra en el ALB.

✔ La cola de cotización se vacía, y `GET /originaciones/<id>` de la prueba del
paso 4 muestra `OFERTA_LISTA`.

## 6. Corridas del experimento (EC2 de carga con k6)
```bash
sudo dnf install -y https://dl.k6.io/rpm/repo.rpm && sudo dnf install -y k6   # o el binario de GitHub
k6 run -e DISTRIBUCION_URL=http://<alb-interno> -e CORRIDA=<nombre> \
  --summary-export resultados/<nombre>.json infra-eda/experimento/carga-originaciones.js
```

| Corrida | ORIGINACION_MODO | Workers | Qué muestra |
|---|---|---|---|
| sync | sync | 0 | Línea base: la cotización en línea se degrada |
| eda-1w | eda | 1 | La cola absorbe la ráfaga; con 1 worker el lag crece |
| eda-2w / eda-4w | eda | 2 / 4 | Consumidores competidores: más throughput, menos lag |
| eda-falla | eda | 2 | Terminar una instancia a mitad del pico: 0 pérdidas |

Capacidad de referencia: con `PERFILAMIENTO_COSTO_MS=40`, un worker (Node usa
un hilo) procesa ~25 originaciones/s. El pico es de 33/s, así que con 1 worker
el lag crece todo el pico (puede pasar de 60 s) y con 2 o más se mantiene
acotado. Esa diferencia es la que el informe tiene que mostrar.

Después de cada corrida, cuando la cola esté en 0:
```bash
PGSSLMODE=require psql -h <endpoint-rds-cotizacion> -U cotizacion -d cotizacion \
  -v desde="'<desde que imprimió k6>'" -f infra-eda/experimento/metricas.sql
```
Y en CloudWatch: `ApproximateNumberOfMessagesVisible` y
`ApproximateAgeOfOldestMessage` de la cola de cotización (profundidad y edad),
CPU de asg-cotizacion, asg-perfilamiento y la RDS.

## Presupuesto de vCPU (máx. 32 en el Learner Lab)
Revisa el inventario antes de la corrida de 4 workers: 4 × t3.medium = 8 vCPU.
Si no alcanza, usa t3.small para los workers o baja temporalmente el mínimo de
asg-distribucion.
