# Guion del video · ASR QS-005 · Detección de sondeo de alcance (Martin)

**Duración: 8:00.** Orden obligatorio: contexto → consola AWS → tácticas en
código → ejecución y resultados.

**Antes de grabar** (sin esto se pierden 3 minutos en cámara):
- Stack arriba y verificación del README §6 pasada.
- Cuotas de los legítimos puestas (README §7).
- 4 pestañas de consola abiertas: EC2 · SNS · SQS · CloudWatch.
- 3 terminales: (1) k6 en el portátil, (2) SSH a la EC2 con `cd /opt/solventa`,
  (3) `psql` a la BD de antifraude.
- Los comandos ya en el historial (`history` con flecha arriba).
- Diagramas de Helix exportados a imagen.

---

## 1 · Contexto (0:00 – 1:30)

| Tiempo | Qué se ve | Qué se dice |
|---|---|---|
| 0:00–0:25 | Lámina del escenario QS-005 | "Un socio con **certificado mTLS válido** intenta acceder a recursos y endpoints de **otros socios**, siempre **por debajo de su cuota** de 10 req/s. El Validador le responde 403 a cada intento, pero **no tiene memoria**: puede sondear indefinidamente. El rate limiter no lo frena porque nunca excede la cuota." |
| 0:25–0:55 | Diagrama de **componentes** de Helix | "La respuesta son tres piezas nuevas: el **chequeo de blocklist**, que va antes de todo en Distribución; **ms-antifraude**, que cuenta los rechazos por socio en una ventana deslizante; y dos eventos nuevos en el bus." |
| 0:55–1:15 | Diagrama de **concurrencia** | "El camino: 403 → `distribucion.AccesoRechazado` → ventana de 30 s en Redis → al décimo rechazo, incidente y `antifraude.ActorBloqueado` → Distribución escribe la blocklist. El 403 al socio **no espera** nada de esto." |
| 1:15–1:30 | Lámina de medidas | "Cuatro medidas: bloqueo **p95 ≤ 500 ms y p99 ≤ 1 s**, en el **100 % de las réplicas**, **0 falsos positivos**, y los legítimos a 75 TPS con **≤10 % de degradación y 0 errores 5xx**." |

## 2 · Consola AWS (1:30 – 3:00)

| Tiempo | Qué se ve | Qué se dice |
|---|---|---|
| 1:30–1:50 | **EC2 → Instances** | "La instancia del experimento, con **LabInstanceProfile**: de ahí salen las credenciales de SNS y SQS, no hay llaves en ningún `.env`." Mostrar el security group: **solo 443 y 22**. |
| 1:50–2:10 | SSH: `sudo docker compose ps` | "Doce contenedores: el gateway mTLS, **dos réplicas** de Distribución, antifraude, el Redis compartido, su Postgres y los seis mocks de los vecinos." |
| 2:10–2:30 | **SNS → Topics** | "Dos topics: `distribucion-AccesoRechazado`, al que ahora se suscribe también Antifraude, y `antifraude-ActorBloqueado`, nuevo." |
| 2:30–2:50 | **SQS → Queues** | "Las dos colas con **SSE-SQS** y su **DLQ** con `maxReceiveCount=5`. Las DLQ en **cero**: ningún evento se quedó sin procesar." Abrir la policy de una cola: "solo este topic puede escribirle, por `SourceArn`." |
| 2:50–3:00 | **CloudWatch → SQS metrics** | "`ApproximateAgeOfOldestMessage` plano: la detección no se atrasa." |

## 3 · Tácticas en código (3:00 – 5:00)

| Tiempo | Archivo | Qué se dice |
|---|---|---|
| 3:00–3:25 | `infra-eda/despliegue/gateway/nginx-antifraude.conf` | "`ssl_verify_client on`: sin certificado de la Solventa-CA no se pasa del handshake. Y `proxy_set_header X-Socio-Id $socio_id`, con el CN del certificado: el gateway **establece** la identidad, el socio no la afirma. **Por eso el socioId que cuenta Antifraude es confiable.**" |
| 3:25–3:50 | `ms-distribucion/src/validador-socio/auditoria.filter.ts` | "El filtro global ya veía **todos** los 403: los del Validador y los que propaga el dueño del dato por recurso ajeno. Se le agregó una línea. Y tres reglas: no se publica el 403 de ya-bloqueado —si no, Antifraude reabriría incidentes en bucle—, solo se publica si hay `X-Socio-Id`, y se clasifica el motivo." |
| 3:50–4:15 | `ms-distribucion/src/antifraude/publicador-rechazos.service.ts` | "**Fire-and-forget**: `publicar()` no es async a propósito. El 403 del socio no puede esperar a SNS; si SNS se cae, se reintenta en memoria y el 403 sale igual." |
| 4:15–4:45 | `ms-antifraude/src/antifraude/ventana.lua.ts` | **La pieza central.** "`ZREMRANGEBYSCORE`, `ZADD`, `ZCARD` y, si dispara, `ZRANGE` + `DEL`, en **una sola operación atómica**. Es Lua y no MULTI porque hay que ramificar. Tres decisiones: el **score es el `occurredAt`** del rechazo, no la hora del consumidor, así un reintento de SQS no mueve la ventana; el **miembro empieza por el `eventId`**, así una reentrega no cuenta dos veces; y al disparar se hace **`DEL`**, la ventana se consume, si no los rechazos 11 y 12 abrirían un incidente cada uno." |
| 4:45–5:00 | `ms-distribucion/src/antifraude/blocklist.guard.ts` + `antifraude.module.ts` | "Registrado como **`APP_GUARD` global**: Nest ejecuta los globales antes que los de controller, así que corre **antes** del rate limiter y del Validador, sin reordenar el `@UseGuards` de nadie y cubriendo también `/originaciones`. Y es **fail-open**: si Redis se cae, la API sigue; esto es detección, no autorización." |

## 4 · Ejecución y resultados (5:00 – 8:00)

| Tiempo | Qué se ve | Qué se dice |
|---|---|---|
| 5:00–5:20 | Terminal 1: `k6 run ...` arrancando | "75 TPS de tres socios legítimos, con sus certificados, más el atacante a **5 req/s**: por debajo de la cuota, a propósito." |
| 5:20–5:50 | El log de k6 con `ciclo N: BLOQUEADO tras 10 sondeos` | "Diez rechazos y queda bloqueado. Diez ciclos, esperando el TTL entre cada uno, para medir treinta… diez veces la latencia." |
| 5:50–6:15 | Terminal 2: `redis-cli get blocklist:<atacante>` y `ttl` | "La blocklist en el Redis **compartido**, con su TTL de 60 s. No está en memoria de un proceso: por eso vale para las dos réplicas." |
| 6:15–6:40 | `curl` con el certificado del atacante contra el gateway, 4 veces | "Round-robin entre las dos réplicas, y las dos responden **403 `ACTOR_BLOQUEADO`**. Ninguna de las dos consultó cuota ni scopes: el guard global cortó antes." |
| 6:40–7:05 | Terminal 2: `sudo bash latencias.sh` | "**p95 y p99** del bloqueo completo: desde el `occurredAt` del décimo rechazo hasta la escritura de la blocklist. Objetivo 500 y 1000 ms." |
| 7:05–7:30 | Terminal 3: `metricas-antifraude.sql` | "Un incidente por ciclo, sin duplicados. **Cero filas** en falsos positivos, aunque un socio legítimo cometió 3 rechazos cada 30 s. Y **100 %** de los rechazos del patrón vinculados al incidente por `correlationId`." |
| 7:30–7:45 | Resumen de k6 + comparación con la corrida base | "Los legítimos: p95 a X ms contra Y de la corrida base sin ataque, dentro del 10 %, y **cero 5xx**." |
| 7:45–8:00 | Tabla final medida / objetivo / resultado + `curl` del intruso | "Las cuatro medidas cumplidas. Y el cierre: un certificado bien formado de **otra CA** no pasa del handshake." |

---

## Comandos exactos, en orden

```bash
# Terminal 1 (portátil)
cd ~/solventa-eda/infra-eda/experimento
cp ../despliegue/gateway/certs/{ca.crt,atacante.*,legitimo-*} certs/ 2>/dev/null || mkdir -p certs
k6 run -e GATEWAY_IP=$IP -e CORRIDA=ataque -e CICLOS=10 \
  --summary-export resultados/ataque.json carga-antifraude.js

# Terminal 2 (EC2)
cd /opt/solventa
sudo docker exec redis redis-cli get blocklist:123e4567-e89b-12d3-a456-426614174003
sudo docker exec redis redis-cli ttl blocklist:123e4567-e89b-12d3-a456-426614174003
sudo bash latencias.sh

# Terminal 3 (EC2)
sudo docker exec -i postgres-antifraude psql -U antifraude -d antifraude \
  -v desde="'<el desde que imprimió k6>'" -f /opt/solventa/metricas-antifraude.sql
```

## Corrida base (grabar ANTES, solo mostrar el número)

```bash
ssh ... "cd /opt/solventa && sudo sed -i 's/ANTIFRAUDE_ENABLED=true/ANTIFRAUDE_ENABLED=false/' .env && \
  sudo docker compose -f docker-compose.aws.yml up -d distribucion-1 distribucion-2"
k6 run -e GATEWAY_IP=$IP -e CORRIDA=base -e CON_ATAQUE=false -e DURACION_S=120 \
  --summary-export resultados/base.json carga-antifraude.js
# volver a true y recrear antes de la corrida con ataque
```
