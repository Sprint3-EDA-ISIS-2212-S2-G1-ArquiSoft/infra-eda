# AWS desde cero con CloudFormation · experimento de originaciones

Una sola plantilla (`experimento-originaciones.yaml`) crea todo lo que usa el
experimento en el Learner Lab:

| Recurso | Qué corre | Tamaño |
|---|---|---|
| ALB interno `solventa-eda-interno` | :80 distribución, :8081 cotización, :8082 catálogo | |
| `asg-distribucion` | ms-distribucion | 2 × t3.small |
| `asg-cotizacion` | ms-cotizacion (MODE=api) + ms-catalogo | 2 × t3.small |
| `asg-perfilamiento` | ms-cotizacion (MODE=worker), **sin ALB** | 0–4 × t3.small |
| `solventa-soporte` | ms-identidad + ms-terceros (Open Data 20–80 ms) | t3.small |
| `solventa-infra` | Redis de distribución y de cotización; inicializa las RDS | t3.small |
| `solventa-carga-k6` | k6 + scripts del experimento | t3.medium |
| RDS `solventa-cotizacion` | BD de cotización (SSL obligatorio) | db.t3.micro |
| RDS `solventa-soporte` | BD de catálogo e identidad | db.t3.micro |
| SNS + SQS + DLQ | CreditoOriginado y OfertaVidaHipotecarioGenerada | |

Máximo 22 vCPU con 4 workers (el lab permite 32). No incluye el gateway mTLS:
k6 le pega al ALB interno con `X-Socio-Id`, como en el sprint 2.

> Esta plantilla ya crea los topics y colas: **no** corras también
> `aws/01-broker-aws.sh` en la misma cuenta.

## 1. Imágenes en Docker Hub (desde la carpeta Sprint3, en PowerShell)

`ms-distribucion:eda` y `ms-cotizacion:eda` ya están. Faltan cuatro:

```powershell
$U="ivonnemariana04"
foreach ($r in "ms-terceros","ms-catalogo","ms-identidad") {
  docker build --platform linux/amd64 -t "$U/$($r):eda" $r
  docker push "$U/$($r):eda"
}
docker build --platform linux/amd64 -f infra-eda/despliegue/tools/Dockerfile -t "$U/solventa-tools:eda" .
docker push "$U/solventa-tools:eda"
```
`solventa-tools` lleva los `init.sql`, el script de k6 y `metricas.sql`. Si
cambias alguno de esos archivos, vuelve a construirla y subirla.

## 2. Crear el stack (unos 15–20 min, casi todo es RDS)

1. Learner Lab → **Start Lab** → consola de AWS, región **us-east-1**.
2. **CloudFormation → Create stack → With new resources**.
3. *Upload a template file* → `experimento-originaciones.yaml` → Next.
4. Stack name: `solventa-eda`. Parámetros:
   - `DbPassword`: una clave de solo letras y números (mín. 8). **Anótala.**
   - Lo demás con los valores por defecto (`eda`, 2 workers, costo 40 ms).
5. Next → Next → **Submit**.

✔ Estado `CREATE_COMPLETE`. En la pestaña **Outputs** quedan el DNS del ALB,
la IP del nodo k6 y las URLs de las colas.

Si falla por la versión de PostgreSQL, en RDS → Create database mira qué 16.x
ofrece y ponla en `DbEngineVersion`.

## 3. Comprobar que todo responde

Espera unos 5 minutos después de `CREATE_COMPLETE`, porque las instancias
todavía descargan imágenes e inicializan las bases.

Conéctate al nodo de carga desde **EC2 → Instances → solventa-carga-k6 →
Connect → EC2 Instance Connect → Connect**, y corre:
```bash
cd /opt/experimento
./prueba.sh
```
✔ La primera línea dice `"estado":"PENDIENTE"` y la segunda
`"estado":"OFERTA_LISTA"` con la prima.

Si algo no responde: EC2 → Target groups → los 3 TG deben estar `healthy`.
Para ver logs de una instancia, conéctate a ella igual y corre
`sudo docker logs <contenedor>` (`distribucion`, `cotizacion`,
`cotizacion-worker`, `identidad`, `terceros`). En `solventa-infra`,
`sudo cat /var/log/cloud-init-output.log | tail -30` debe terminar en
"Bases listas".

## 4. Corridas del experimento

Cada corrida completa dura ~21 min (3 base + 1 rampa + 10 pico + 2 bajada +
5 cola). Antes de la primera, una de calentamiento de 2 min:
```bash
./correr.sh calentamiento -e BASE_S=60 -e RAMPA_S=10 -e PICO_S=30 -e BAJADA_S=10 -e COLA_S=10
```

Para cambiar de corrida: **CloudFormation → solventa-eda → Update → Use
existing template** y cambia solo los parámetros de la tabla. Espera
`UPDATE_COMPLETE` y unos 3 min a que las instancias nuevas arranquen.

| # | Corrida | OriginacionModo | WorkerCount | Comando en el nodo k6 |
|---|---|---|---|---|
| 1 | Línea base síncrona | sync | 0 | `./correr.sh sync` |
| 2 | Eventos, 1 worker | eda | 1 | `./correr.sh eda-1w` |
| 3 | Eventos, 2 workers | eda | 2 | `./correr.sh eda-2w` |
| 4 | Eventos, 4 workers | eda | 4 | `./correr.sh eda-4w` |
| 5 | Falla de un worker | eda | 2 | `./correr.sh eda-falla` y, a mitad del pico (~min 8), EC2 → terminar una instancia `solventa-perfilamiento` |

Usa siempre un nombre distinto: el nombre forma la `referenciaCredito`, y si
se repite, Distribución trata las originaciones como reintentos.

Al empezar, k6 imprime una línea `metricas: ... desde="'2026-...'"`. Cuando
termine **y la cola esté en 0** (SQS → `cotizacion--distribucion-CreditoOriginado`
→ Messages available = 0):
```bash
./metricas.sh '2026-12-03T15:00:00.000Z'      # el "desde" de esa corrida
```
Los resultados de k6 quedan en `/opt/experimento/resultados/<corrida>.json` y `.log`.

## 5. Evidencias para el informe y el video

- **k6:** p95/p99 de `cotizacion_online` por fase y `originaciones_aceptadas`.
- **metricas.sql:**
  - ofertas = aceptadas, con 0 duplicados;
  - lag p50/p95/p99;
  - reparto por worker;
  - lag por minuto.
- **CloudWatch → SQS** (cola de créditos):
  - `ApproximateNumberOfMessagesVisible` muestra la cola absorbiendo la ráfaga;
  - `ApproximateAgeOfOldestMessage`.
- **CloudWatch → EC2:** CPU de `asg-cotizacion` frente a `asg-perfilamiento`. En sync sube la CPU de cotización; en eda sube la del worker.
- **Video:** consola de EC2 (los 3 ASG), SQS, SNS y CloudFormation, y la terminal de k6 corriendo.

## 6. Al terminar

**CloudFormation → solventa-eda → Delete** borra todo (incluidas las RDS) y
deja de gastar crédito. Para volver a montarlo, se repite el paso 2.

Si el lab se apaga entre sesiones, las EC2 se detienen y al volver arrancan
solas (revisa también que las RDS estén `Available`). Los contenedores se reinician porque usan
`--restart unless-stopped`. La IP pública del nodo k6 puede cambiar.
