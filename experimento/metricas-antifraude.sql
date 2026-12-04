-- Metricas del ASR de deteccion de sondeo de alcance (BD de antifraude).
--
-- Uso:  psql -h localhost -p 5437 -U antifraude -d antifraude \
--         -v desde="'2026-12-04 10:00'" -f metricas-antifraude.sql
-- Sin -v desde, toma todas las filas.
\if :{?desde}
\else
  \set desde '''1970-01-01'''
\endif

\echo '== 1) Incidentes y latencia de DETECCION (occurredAt del rechazo 10 -> incidente)'
SELECT socio_id,
       count(*)                                                       AS incidentes,
       min(conteo_rechazos)                                           AS min_rechazos,
       max(conteo_rechazos)                                           AS max_rechazos,
       count(*) FILTER (WHERE publicado_en IS NULL)                   AS sin_publicar,
       round(percentile_cont(0.50) WITHIN GROUP (ORDER BY deteccion_ms))  AS p50_ms,
       round(percentile_cont(0.95) WITHIN GROUP (ORDER BY deteccion_ms))  AS p95_ms,
       round(percentile_cont(0.99) WITHIN GROUP (ORDER BY deteccion_ms))  AS p99_ms,
       round(max(deteccion_ms))                                       AS max_ms
FROM (
  SELECT *, extract(epoch FROM (detectado_en - decimo_rechazo_en)) * 1000 AS deteccion_ms
  FROM incidentes
  WHERE decimo_rechazo_en >= :desde::timestamptz
) t
GROUP BY socio_id ORDER BY incidentes DESC;

\echo ''
\echo '== 2) FALSOS POSITIVOS: incidentes de socios legitimos (debe dar 0 filas)'
-- Los tres socios con certificado legitimo del experimento. El atacante es
-- 123e4567-...-174003 (socio C), que NO esta en esta lista.
SELECT socio_id, count(*) AS incidentes, min(detectado_en) AS primero
FROM incidentes
WHERE decimo_rechazo_en >= :desde::timestamptz
  AND socio_id IN ('123e4567-e89b-12d3-a456-426614174001',
                   '00000000-0000-4000-8000-000000000001',
                   '00000000-0000-4000-8000-000000000002')
GROUP BY socio_id;

\echo ''
\echo '== 3) TRAZABILIDAD: rechazos procesados vs. vinculados a un incidente'
-- Todo rechazo del patron tiene que aparecer en los correlation_ids de algun
-- incidente. "huerfanos" son los rechazos de una ventana que no llego al
-- umbral (el residuo del ultimo ciclo y los 3/30s del socio legitimo): se
-- listan aparte para que el 100 % se calcule solo sobre el patron.
WITH vinculados AS (
  SELECT DISTINCT unnest(correlation_ids) AS correlation_id, socio_id
  FROM incidentes WHERE decimo_rechazo_en >= :desde::timestamptz
),
procesados AS (
  SELECT correlation_id, socio_id FROM processed_events
  WHERE procesado_en >= :desde::timestamptz
)
SELECT p.socio_id,
       count(*)                                              AS rechazos_procesados,
       count(v.correlation_id)                               AS vinculados_a_incidente,
       count(*) - count(v.correlation_id)                    AS huerfanos,
       round(100.0 * count(v.correlation_id) / count(*), 2)  AS pct_vinculados
FROM procesados p
LEFT JOIN vinculados v
       ON v.correlation_id = p.correlation_id AND v.socio_id = p.socio_id
GROUP BY p.socio_id ORDER BY rechazos_procesados DESC;

\echo ''
\echo '== 4) IDEMPOTENCIA: un incidente por ciclo, sin duplicados'
SELECT count(*)                       AS incidentes,
       count(DISTINCT evento_bloqueo_id) AS eventos_distintos,
       count(DISTINCT id)             AS ids_distintos
FROM incidentes WHERE decimo_rechazo_en >= :desde::timestamptz;

\echo ''
\echo '== 5) Detalle por incidente (para el anexo del informe)'
SELECT id, socio_id, conteo_rechazos,
       array_length(correlation_ids, 1) AS n_correlation_ids,
       decimo_rechazo_en, detectado_en,
       round(extract(epoch FROM (detectado_en - decimo_rechazo_en)) * 1000) AS deteccion_ms,
       round(extract(epoch FROM (publicado_en - detectado_en)) * 1000)      AS publicacion_ms,
       detector
FROM incidentes
WHERE decimo_rechazo_en >= :desde::timestamptz
ORDER BY decimo_rechazo_en;
