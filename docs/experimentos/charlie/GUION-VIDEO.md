# Guión del Video · Experimento Sprint 3 (EDA) · ASR Seguridad (Charlie)

> **Duración objetivo:** **6 min 45 s – 7 min 15 s** (límite estricto de la rúbrica: **máximo 8 minutos**).
> **Regla de oro de la rúbrica:** Narrar con palabras propias (**NO leer**), seguir estrictamente el orden **1. Contexto → 2. Despliegue en AWS → 3. Tácticas en código/AWS → 4. Ejecución de la prueba mostrando funcionalidad de negocio**, y que todo coincida 1-a-1 con lo diseñado en Hélix.

---

## Preparación ANTES de dar clic en Grabar (ahorra ~2 minutos muertos)

Ten estas **6 pestañas/ventanas ya abiertas y cargadas**:
1. **Pestaña 1:** Hélix (tu ASR `QS-003` + Diagrama Funcional o de Despliegue).
2. **Pestaña 2:** Consola AWS → **EC2 Instances** (filtrando `solventa-*-seguridad`).
3. **Pestaña 3:** Consola AWS → **RDS → `solventa-seguridad-rds`** (pestaña *Configuration* mostrando `Encryption: Enabled` y Parameter Group).
4. **Pestaña 4:** Consola AWS → **SNS** (topic `siniestros-SiniestroAprobado` con sus suscripciones) y **SQS** (colas `terceros--*`, `auditoria--*` + DLQ mostrando `Encryption: SSE-SQS` y `maxReceiveCount: 5`).
5. **Ventana 5 (VS Code):** 4 archivos ya abiertos en pestañas:
   * `infra-eda/experimento-seguridad/vault/init-vault.sh`
   * `ms-siniestros/src/seguridad/vault-client.service.ts`
   * `ms-siniestros/src/seguridad/dlp.service.ts`
   * `ms-terceros/src/seguridad/vault-pci.service.ts`
6. **Ventana 6 (Terminal EC2 Instance Connect en `solventa-pruebas-seguridad`):** ya logueado en `/opt/experimento` y habiendo corrido `./health.sh` previamente para confirmar que todo está verde.

---

## Estructura minuto a minuto (Orden obligatorio)

### 1. Contexto (`0:00 – 0:55` · ~55 s)
* **Qué mostrar en pantalla:** Pestaña 1 (Hélix: ASR `QS-003` y diagrama del flujo `ms-siniestros → SNS/SQS → ms-terceros + ms-auditoria` + `HashiCorp Vault`).
* **Qué decir (con tus palabras):**
  * "Hola, soy Carlos y mi ASR individual de Sprint 3 es **Seguridad: Datos personales y financieros** en versión reforzada para arquitectura dirigida por eventos."
  * "El enunciado base pide cifrado en tránsito y reposo, tokenización de PII y PCI-DSS en pagos. Al pasar a EDA, el reto crece porque los datos sensibles ahora viajan por SNS/SQS y llegan a múltiples consumidores —como `ms-auditoria`— que **no** deben ver ni cédulas ni tarjetas, y además en AWS Learner Lab todas las instancias comparten el mismo `LabRole`."
  * "Por eso endurecimos el escenario sobre el flujo real de **aprobación y desembolso de siniestros** integrando **3 microservicios por eventos** (`ms-siniestros`, `ms-terceros` y `ms-auditoria`): exigimos **0 datos PII/PAN en claro** en broker, DLQ, logs y bases de datos, **100% de bloqueo** frente a consumidores no autorizados y fugas DLP, con overhead de Vault **p95 ≤ 50 ms** a 20 TPS."

---

### 2. Despliegue en consola de AWS (`0:55 – 2:15` · ~1 min 20 s)
* **Qué mostrar en pantalla:** Pestañas 2, 3 y 4 de la consola AWS (rápido, sin esperar recargas).
* **Qué decir:**
  * *(EC2)* "Todo se desplegó con CloudFormation (`experimento-seguridad-datos.yaml`). Aquí tenemos las 3 instancias en nuestra VPC: `solventa-vault-seguridad` con HashiCorp Vault, `solventa-servicios-seguridad` corriendo los contenedores Docker de `ms-siniestros`, `ms-terceros` y `ms-auditoria`, y `solventa-pruebas-seguridad` desde donde corremos las pruebas."
  * *(RDS)* "En RDS tenemos `solventa-seguridad-rds` (PostgreSQL 16) con 3 bases lógicas aisladas (`siniestros`, `terceros`, `auditoria`). Como ven en *Configuration*, tiene **`StorageEncrypted = Enabled`** (cifrado en reposo), `PubliclyAccessible = No`, y su Parameter Group fuerza **`rds.force_ssl = 1`** para obligar TLS 1.2+ en tránsito."
  * *(SNS + SQS)* "Y en la capa EDA tenemos el topic SNS `siniestros-SiniestroAprobado` haciendo *fan-out* hacia las colas SQS independientes de `terceros` y `auditoria` (más una cola espejo de inspección), todas con **`SSE-SQS` habilitado**, Queue Policy restringida al ARN del topic y DLQ tras 5 fallos (`maxReceiveCount = 5`)."

---

### 3. Tácticas implementadas en código y AWS (`2:15 – 4:05` · ~1 min 50 s)
* **Qué mostrar en pantalla:** Ventana 5 (VS Code — saltar rápido entre los 4 archivos abiertos).
* **Qué decir:**
  * **Táctica 1 — Tránsito y reposo:** "Ya vimos en AWS `StorageEncrypted`, `rds.force_ssl=1` y `SSE-SQS`; en `app.module.ts` de los servicios se fuerza `DB_SSL=true` y hacia SNS/SQS el SDK va siempre por HTTPS 443."
  * **Táctica 2 y 3 — Tokenización PII/PCI + Cifrado a nivel de payload AES-256-GCM + Mínimo privilegio en Vault:**
    * *(Muestra `init-vault.sh`)* "Como en Learner Lab no podemos crear roles IAM distintos por servicio, implementamos mínimo privilegio real con políticas en HashiCorp Vault: `siniestros-policy` **solo** puede crear tokens y cifrar en Transit (`aes256-gcm96`, tiene `decrypt` denegado); `terceros-pci-policy` **solo** puede leer tokens y descifrar para pagar; y `auditoria-denied-policy` tiene `deny` explícito — de hecho `ms-auditoria` ni siquiera tiene cliente ni token de Vault."
    * *(Muestra `vault-client.service.ts` en `ms-siniestros`)* "Al aprobar un siniestro en `POST /siniestros/aprobar`, `ms-siniestros` guarda nombre, documento y tarjeta en Vault KV, cifra el bloque sensible con Vault Transit (`vault:v1:...`), y guarda en PostgreSQL y publica en SNS únicamente tokens opacos (`tok_pii_*`, `tok_pay_*`) y los últimos 4 dígitos enmascarados."
    * *(Muestra `vault-pci.service.ts` y `siniestros-aprobados.consumer.ts` en `ms-terceros`)* "Cuando `ms-terceros` consume el evento, primero valida idempotencia por `eventId`/`siniestroId` en `BD Terceros` para evitar doble pago, luego descifra y detokeniza en Vault solo en memoria para ejecutar el desembolso en la pasarela PCI sin loguear nunca PII ni PAN."
  * **Táctica 4 — Compuerta DLP antes de SNS:**
    * *(Muestra `dlp.service.ts` y `publicador-eventos.service.ts`)* "Antes de cada `PublishCommand` a SNS, el publicador ejecuta `DlpService.validarSinFugas`, que escanea el JSON con validación real del **algoritmo de Luhn** para tarjetas, reglas de CVV y campos PII sin tokenizar. Si detecta cualquier fuga en claro, corta la publicación con HTTP `422` antes de tocar SNS."

---

### 4. Ejecución de la prueba en vivo mostrando funcionalidad de negocio (`4:05 – 7:00` · ~2 min 55 s)
* **Qué mostrar en pantalla:** Ventana 6 (terminal de `solventa-pruebas-seguridad`).
* **Comandos a ejecutar en vivo:**
  1. `/opt/experimento/health.sh` (5 s — confirma servicios + Vault arriba).
  2. `/opt/experimento/correr-todo.sh` (~35–45 s de ejecución real mientras narras cada prueba en pantalla!).
* **Qué ir narrando mientras salen los resultados en vivo:**
  * **Durante Prueba 1 (Funcionalidad de negocio + PCI-DSS + Cifrado):**
    * "Arranca la Prueba 1: se envían **200 aprobaciones reales de siniestros a 20 TPS** con PII y tarjetas sintéticas Luhn hacia `POST /siniestros/aprobar`."
    * "Vemos que los **200 siniestros** se aprueban, `ms-terceros` detokeniza y completa los **200/200 desembolsos** en la pasarela PCI (y además reinyectamos 1 evento duplicado y la idempotencia lo ignora: 0 pagos dobles), y `ms-auditoria` registra los **200/200 eventos** en su tabla `append-only`."
    * "El escaneo forense sobre SQS y sobre las 3 bases de datos (`siniestros`, `terceros`, `auditoria`) confirma **`0` fugas de PII o PAN en texto plano**."
    * "También confirmamos vía AWS CLI `rdsStorageEncrypted: true`, `rdsForceSsl: true`, `sqsManagedSseEnabled: true`, y el overhead de Vault queda en **`p95` muy por debajo de los 50 ms**."
  * **Durante Prueba 2 (Ataque de exfiltración desde SQS):**
    * "En la Prueba 2 nuestro script atacante usa el `LabRole` compartido para leer un mensaje real directo de SQS. Miren el JSON impreso en pantalla: solo hay `tok_pii_*`, `tok_pay_*`, `****-****-****-XXXX` y el ciphertext `vault:v1:...` — cero datos sensibles."
    * "Luego lanza **60 intentos de descifrado y detokenización contra Vault** usando el token de `auditoria`, el de `siniestros` (que solo cifra), un token forjado y sin token: **60/60 bloqueados (100% `403 Forbidden`)**, `0` datos exfiltrados."
  * **Durante Prueba 3 (Inyección de fugas DLP):**
    * "En la Prueba 3 inyectamos **100 payloads con datos en claro** (35 PANs Luhn, 35 PII y 30 CVV) hacia el publicador: el filtro DLP bloquea **100/100 con HTTP `422`** y `deltaEventosPublicadosSns = 0`, demostrando que ni un solo mensaje sensible tocó SNS."
  * **Cierre (`6:45 – 7:05` · ~20 s):**
    * *(Señala el `Resumen Ejecutivo` y `HIPÓTESIS CUMPLIDA: SI`)* "Con esto se valida la hipótesis: el flujo de negocio de desembolso de siniestros opera al 100% sobre EDA en AWS con 0 exposiciones de PII/PAN, aislamiento PCI-DSS real y un overhead mínimo en Vault. Muchas gracias."
