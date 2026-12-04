SELECT count(*)                                   AS ofertas,
       count(DISTINCT originacion_id)             AS originaciones_distintas,
       count(*) - count(DISTINCT originacion_id)  AS duplicados
FROM ofertas_vida_hipotecario
WHERE referencia_credito LIKE :'corrida' || '-%';

SELECT count(*) AS originadas_en_falla,
       sum(CASE WHEN generada_en < :'recuperacion'::timestamptz THEN 1 ELSE 0 END)
         AS con_oferta_antes_de_recuperar
FROM ofertas_vida_hipotecario
WHERE referencia_credito LIKE :'corrida' || '-%'
  AND originada_en >= :'inicio_falla'::timestamptz
  AND originada_en <  :'recuperacion'::timestamptz;

SELECT round(extract(epoch FROM (max(generada_en) - :'recuperacion'::timestamptz))::numeric, 1)
         AS drenado_s
FROM ofertas_vida_hipotecario
WHERE referencia_credito LIKE :'corrida' || '-%'
  AND originada_en <  :'recuperacion'::timestamptz;

SELECT date_trunc('minute', generada_en) AS minuto, count(*) AS ofertas
FROM ofertas_vida_hipotecario
WHERE referencia_credito LIKE :'corrida' || '-%'
GROUP BY 1 ORDER BY 1;