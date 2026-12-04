# Experimento · ASR QS-005 · Detección de sondeo de alcance (Martin)

- Diseño, despliegue y verificación: [`despliegue/antifraude/README.md`](../../../despliegue/antifraude/README.md)
- Carga: [`experimento/carga-antifraude.js`](../../../experimento/carga-antifraude.js)
- Métricas: [`experimento/metricas-antifraude.sql`](../../../experimento/metricas-antifraude.sql) · [`experimento/latencias.sh`](../../../experimento/latencias.sh)
- Guion del video: [`guion-video.md`](guion-video.md)

## Medidas y objetivos

| # | Medida | Objetivo |
|---|---|---|
| 1 | Latencia del bloqueo (occurredAt del rechazo 10 → blocklist en Redis) | p95 ≤ 500 ms · p99 ≤ 1 s |
| 2 | Réplicas que aplican el bloqueo | 100 % |
| 3 | Falsos positivos (socio legítimo con 3 rechazos/30 s) | 0 |
| 4 | Socios legítimos a 75 TPS | p95 ≤ base +10 % · 0 errores 5xx |
| 5 | Rechazos del patrón vinculados al incidente por correlationId | 100 % |

## Resultados

Pendiente de la corrida en AWS. Llenar con `resultados/ataque.json`,
`resultados/base.json`, la salida de `latencias.sh` y la de
`metricas-antifraude.sql`.

| # | Medida | Objetivo | Resultado | ✓ |
|---|---|---|---|---|
| 1 | p95 / p99 del bloqueo | 500 / 1000 ms | | |
| 2 | Réplicas bloqueadas | 2 / 2 | | |
| 3 | Falsos positivos | 0 | | |
| 4 | p95 legítimos (vs. base) | +10 % máx. | | |
| 5 | Trazabilidad | 100 % | | |

## Limitaciones declaradas de este montaje

1. Las dos réplicas son contenedores en una EC2, no dos AZ detrás de un ALB. Lo
   que el ASR mide —que el bloqueo valga en todas las réplicas por el Redis
   compartido— no cambia.
2. La BD de antifraude es un contenedor PostgreSQL, no una RDS con
   `StorageEncrypted` y `rds.force_ssl=1`. SSE-SQS, las DLQ y TLS hacia SNS/SQS
   sí están.
3. La publicación de `ActorBloqueado` es directa a SNS tras el commit (con
   `maxAttempts: 3`), no un outbox con relay. Un fallo de SNS en ese instante
   deja el incidente registrado con `publicado_en = null` y sin bloqueo; la
   consulta 1 de `metricas-antifraude.sql` lo reporta como `sin_publicar`.
4. Los vecinos son los mocks de `ms-distribucion/mocks` (contratos reales), no
   los microservicios desplegados.

## Dos trampas que costaron una corrida cada una (van en el análisis del PDF)

### 1. nginx resuelve el `upstream` una sola vez

Un bloque `upstream` con `server distribucion-1:3000` fija la IP al cargar la
configuración. Cuando una réplica se reinicia (`restart: unless-stopped`, o la
EC2 al volver del lab) Docker le da otra IP, y como las IPs de la red se
reciclan, el gateway puede acabar proxyando a **otro contenedor**: durante el
montaje terminó mandando `POST /cotizar` al mock de identidad.

Arreglo: alias de red compartido por las dos réplicas + `resolver 127.0.0.11
valid=10s` y el host en una variable (`set $backend`), que es lo que fuerza la
re-resolución. Está en `nginx-antifraude.conf` con el comentario.

### 2. k6 no elige de forma fiable entre varios certificados de cliente

`tlsAuth[].domains` debería escoger el certificado por nombre, pero cuando
todos los nombres resuelven al **mismo gateway** (misma IP y puerto) la
elección falla: los 75 TPS legítimos salieron con el certificado del
**atacante**, el gateway leyó su CN y los tres socios legítimos recibieron 403
`ACTOR_BLOQUEADO`. La corrida reportó "falsos positivos" que no existían, y el
atacante necesitó 15 sondeos en vez de 11 porque parte de los suyos se
contaron contra otro socio. `noConnectionReuse: true` **no** lo arregla.

Arreglo: **un proceso k6 por certificado**, con un solo `tlsAuth` y sin
`domains` (el certificado se aplica a todas las peticiones del proceso).
`correr.sh` lanza los cinco procesos a la vez.

> Lectura para el informe: el experimento es sensible a que la identidad del
> socio sea exactamente la del certificado. Las dos trampas eran del
> instrumental, no del sistema, pero las dos producían el mismo síntoma —
> rechazos atribuidos al socio equivocado — que es justo el falso positivo que
> el ASR promete no tener. Verificar la atribución (consulta 2 de
> `metricas-antifraude.sql`) **antes** de dar por buena cualquier corrida.

## Validación previa en local (hecha)

El montaje de AWS se validó completo en el portátil contra LocalStack, con el
mismo `docker-compose.aws.yml` y los mismos certificados:

| Prueba | Resultado |
|---|---|
| mTLS con certificado válido / sin certificado / de otra CA | 200 · 403 · 403 en el handshake |
| El gateway sobrescribe un `X-Socio-Id` enviado por el socio | sí |
| Ataque mixto (5 recursos ajenos + 5 endpoints fuera de alcance) | bloqueado al 11.º sondeo |
| Incidente | 1 fila, 10 rechazos, 10 correlationIds, detección 8–10 ms |
| Latencia del bloqueo (n=6) | p50 21 ms · p95 27 ms · p99 27 ms |
| Falsos positivos (socio con 3 rechazos/30 s, 9 rechazos en la corrida) | 0 incidentes · 0 vinculados |
| Trazabilidad del patrón | 100,00 % |
| Umbrales de k6 (5 procesos) | todos OK |
