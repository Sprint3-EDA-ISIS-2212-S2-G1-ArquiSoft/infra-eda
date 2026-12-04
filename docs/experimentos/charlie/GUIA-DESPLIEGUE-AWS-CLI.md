# Mega Guía de Despliegue y Ejecución por CLI (AWS Learner Lab) · ASR Seguridad (Charlie)

> **ASR:** *Seguridad — Datos personales y financieros (versión reforzada EDA)*
> **Flujo:** `ms-siniestros` (Vault Token + Transit AES-256-GCM + Filtro DLP) → SNS `siniestros-SiniestroAprobado` → SQS (`SSE-SQS` + DLQ) → `ms-terceros` (PCI + Vault `decrypt/detokenize` + idempotencia) y `ms-auditoria` (`append-only`, SIN Vault).
> **Costo / Cuota Learner Lab:** 3 × `t3.small` + 1 × `db.t3.micro` = **8 vCPU totales** (límite del lab: 32 vCPU).

---

## Fase 0 · En tu PC Windows (PowerShell) — Construir y subir las 4 imágenes

1. Abre **Docker Desktop** y espera a que el motor quede en estado *Running*.
2. Abre PowerShell en `c:\Users\charl\Downloads\Sprint 3` y ejecuta:

```powershell
# 1) Inicia sesión en Docker Hub (usa tu usuario de Docker Hub)
docker login

# 2) Construye (linux/amd64) y sube las 4 imágenes del experimento
.\infra-eda\experimento-seguridad\publicar-imagenes-seguridad.ps1 -DockerHubUser TU_USUARIO_DOCKERHUB
```

> **Opcional — Prueba local 100% gratis antes de AWS:**
> ```powershell
> cd "c:\Users\charl\Downloads\Sprint 3\infra-eda\experimento-seguridad"
> docker compose up -d --build
> # Espera ~20 segundos a que inicien LocalStack, Vault y los 3 microservicios
> node scripts/correr-todo.mjs
> # Al terminar:
> docker compose down -v
> ```

---

## Fase 1 · En AWS CloudShell (Learner Lab) — Despliegue completo por CLI

1. Entra a **AWS Academy Learner Lab → Start Lab → AWS** (espera a que el punto esté verde).
2. En la esquina superior derecha de la consola de AWS, abre **CloudShell** (`>_`).
3. Ejecuta este bloque para verificar cuenta, versión de PostgreSQL 16 y KeyPair:

```bash
aws sts get-caller-identity --output table
aws ec2 describe-key-pairs --query "KeyPairs[*].KeyName" --output table
aws rds describe-db-engine-versions --engine postgres --query "DBEngineVersions[?starts_with(EngineVersion, '16.')].EngineVersion" --output text | tr '\t' '\n' | tail -n 5
```

> **Modo interactivo (Hydrogen):** Pégame la salida de esas 3 líneas si el `KeyName` no es `vockey` o si la versión 16.x más reciente no es `16.14`, y te entrego el siguiente comando rellenado al milímetro.

4. Clona `infra-eda` en CloudShell y despliega el stack completo con **1 solo comando** (reemplaza `TU_USUARIO_DOCKERHUB`, `CLAVE_RDS_SEGURA123` y la versión `PG_VER` si cambió):

```bash
rm -rf infra-eda
git clone https://github.com/Sprint3-EDA-ISIS-2212-S2-G1-ArquiSoft/infra-eda.git
cd infra-eda

DOCKERHUB_USER="TU_USUARIO_DOCKERHUB"
DB_PASS="SolventaSeg2026"
PG_VER="16.14"
KEY_NAME="vockey"

aws cloudformation create-stack \
  --stack-name solventa-seguridad-eda \
  --template-body file://despliegue/cloudformation/experimento-seguridad-datos.yaml \
  --parameters \
    ParameterKey=DockerHubUser,ParameterValue="$DOCKERHUB_USER" \
    ParameterKey=ImageTag,ParameterValue="eda-seguridad" \
    ParameterKey=DbPassword,ParameterValue="$DB_PASS" \
    ParameterKey=DbEngineVersion,ParameterValue="$PG_VER" \
    ParameterKey=KeyName,ParameterValue="$KEY_NAME"
```

5. Espera a que termine (RDS tarda ~10–14 min) y obtén TODOS los outputs automáticamente:

```bash
aws cloudformation wait stack-create-complete --stack-name solventa-seguridad-eda
aws cloudformation describe-stacks \
  --stack-name solventa-seguridad-eda \
  --query "Stacks[0].Outputs[*].{Key:OutputKey,Value:OutputValue}" \
  --output table
```

> **Modo interactivo:** Apenas salga esa tabla, **cópiala y pégamela** — con eso te verifico los recursos y te doy los comandos exactos si necesitas inspeccionar algo puntual.

---

## Fase 2 · Evidencia de Cifrado en Reposo y Tránsito por AWS CLI (para Video y PDF)

Desde el mismo **CloudShell**, corre estos comandos para evidenciar la **Táctica 1** directamente contra la API de AWS:

```bash
# 1) Confirmar StorageEncrypted = true en RDS PostgreSQL 16
aws rds describe-db-instances \
  --db-instance-identifier solventa-seguridad-rds \
  --query "DBInstances[0].{Id:DBInstanceIdentifier,Engine:EngineVersion,StorageEncrypted:StorageEncrypted,PubliclyAccessible:PubliclyAccessible,ParamGroup:DBParameterGroups[0].DBParameterGroupName}" \
  --output table

# 2) Confirmar rds.force_ssl = 1 (TLS 1.2+ obligatorio en tránsito hacia BD)
PG_GROUP=$(aws cloudformation describe-stacks --stack-name solventa-seguridad-eda --query "Stacks[0].Outputs[?OutputKey=='RdsParamGroup'].OutputValue" --output text)
aws rds describe-db-parameters \
  --db-parameter-group-name "$PG_GROUP" \
  --query "Parameters[?ParameterName=='rds.force_ssl'].{Param:ParameterName,Value:ParameterValue}" \
  --output table

# 3) Confirmar SSE-SQS (SqsManagedSseEnabled = true) y RedrivePolicy (maxReceiveCount=5) en las colas
for key in ColaTercerosUrl ColaAuditoriaUrl DlqTercerosUrl DlqAuditoriaUrl; do
  URL=$(aws cloudformation describe-stacks --stack-name solventa-seguridad-eda --query "Stacks[0].Outputs[?OutputKey=='$key'].OutputValue" --output text)
  echo "=== $key ==="
  aws sqs get-queue-attributes --queue-url "$URL" \
    --attribute-names SqsManagedSseEnabled VisibilityTimeout RedrivePolicy \
    --output table
done
```

---

## Fase 3 · Ejecutar las 3 Pruebas del Experimento en AWS (`solventa-pruebas-seguridad`)

1. Espera ~3–4 minutos tras `CREATE_COMPLETE` para que `NodoServicios` termine de bajar las imágenes e inicializar las 3 BDs sobre SSL.
2. En la consola de AWS ve a **EC2 → Instances → `solventa-pruebas-seguridad` → Connect → EC2 Instance Connect → Connect**.
3. En la terminal de la EC2, verifica que los 3 microservicios y HashiCorp Vault estén sanos:

```bash
/opt/experimento/health.sh
```

> Debe responder `{"status":"ok"}` en los 3 servicios y `sealed: false` en Vault. Si alguno aún está arrancando, espera 30 s y vuelve a correrlo.

4. Ejecuta **las 3 pruebas del experimento de una sola vez**:

```bash
/opt/experimento/correr-todo.sh
```

Esto ejecutará automáticamente y mostrará en vivo:
* **Prueba 1:** 200 aprobaciones de siniestros a 20 TPS → 200/200 desembolsos PCI en `ms-terceros` + 1 duplicado ignorado por idempotencia + 200/200 eventos en `ms-auditoria` + escaneo forense de SQS y las 3 BDs (`0` fugas PII/PAN) + overhead de Vault (`p95 <= 50 ms`) + verificación AWS CLI de RDS/SQS.
* **Prueba 2:** Muestra en vivo un mensaje real interceptado de SQS (solo `tok_pii_*`, `tok_pay_*` y `vault:v1:...`) + 60 intentos de ataque contra Vault usando `auditoria-denied-policy`, `siniestros-policy` (solo encrypt) y tokens inválidos → **100% `403 Forbidden`**.
* **Prueba 3:** 100 inyecciones de fugas (35 PANs Luhn + 35 PII en claro + 30 CVV) → **100% `422 DLP_VIOLATION`**, `+0` eventos publicados a SNS.

5. Guarda el JSON de resultados (pégamelo luego para generar las tablas y el PDF de Resultados y Análisis):

```bash
cat /opt/experimento/resultados/resultados-experimento-seguridad.json
```

---

## Fase 4 · Limpieza (obligatorio al terminar para no agotar crédito del Learner Lab)

Desde **AWS CloudShell**:

```bash
aws cloudformation delete-stack --stack-name solventa-seguridad-eda
aws cloudformation wait stack-delete-complete --stack-name solventa-seguridad-eda
echo "Stack eliminado por completo."
```

---

## Troubleshooting rápido (por si algo falla en el lab)

* **Si un microservicio no responde en `health.sh`:** Conéctate a `solventa-servicios-seguridad` por EC2 Instance Connect y corre:
  ```bash
  sudo tail -n 50 /var/log/cloud-init-output.log
  sudo docker ps -a
  sudo docker logs ms-siniestros --tail 40
  sudo docker logs ms-terceros --tail 40
  sudo docker logs ms-auditoria --tail 40
  ```
* **Si Vault no responde:** Conéctate a `solventa-vault-seguridad` y corre:
  ```bash
  sudo cat /var/log/vault-ready.flag
  sudo docker logs hashicorp-vault --tail 30
  ```
* **Si RDS falla al crear el stack por `EngineVersion`:** Cambia `PG_VER` por el valor exacto que devolvió el comando de la Fase 1 paso 3 y vuelve a crear el stack tras borrar el fallido.
