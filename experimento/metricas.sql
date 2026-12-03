-- Metricas del ASR de originacion hipotecaria (BD de cotizacion).
-- Uso: psql -h localhost -p 5435 -U cotizacion -d cotizacion -v desde="'2026-12-03 10:00'" -f metricas.sql
-- Sin -v desde toma todas las filas.
\if :{?desde}
\else
  \set desde '''1970-01-01'''
\endif

-- 1) Ofertas, lag y degradacion por modo.
SELECT modo,
       count(*)                                                    AS ofertas,
       count(DISTINCT originacion_id)                              AS originaciones_distintas,
       count(*) - count(DISTINCT originacion_id)                   AS duplicados,
       round(percentile_cont(0.50) WITHIN GROUP (ORDER BY lag_ms)) AS lag_p50_ms,
       round(percentile_cont(0.95) WITHIN GROUP (ORDER BY lag_ms)) AS lag_p95_ms,
       round(percentile_cont(0.99) WITHIN GROUP (ORDER BY lag_ms)) AS lag_p99_ms,
       round(max(lag_ms))                                          AS lag_max_ms,
       sum(CASE WHEN perfil_degradado THEN 1 ELSE 0 END)           AS degradadas
FROM (
  SELECT *, extract(epoch FROM (generada_en - originada_en)) * 1000 AS lag_ms
  FROM ofertas_vida_hipotecario
  WHERE originada_en >= :desde::timestamptz
) t
GROUP BY modo;

-- 2) Reparto entre workers (consumidores competidores).
SELECT worker, count(*) AS ofertas
FROM ofertas_vida_hipotecario
WHERE originada_en >= :desde::timestamptz
GROUP BY worker ORDER BY ofertas DESC;

-- 3) Lag p95 por minuto (para graficar la rafaga y la recuperacion).
SELECT date_trunc('minute', originada_en) AS minuto,
       count(*) AS ofertas,
       round(percentile_cont(0.95) WITHIN GROUP (
         ORDER BY extract(epoch FROM (generada_en - originada_en)) * 1000)) AS lag_p95_ms
FROM ofertas_vida_hipotecario
WHERE originada_en >= :desde::timestamptz
GROUP BY 1 ORDER BY 1;
