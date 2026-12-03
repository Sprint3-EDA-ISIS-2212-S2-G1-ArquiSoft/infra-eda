# Imagen de apoyo del experimento: init de las bases en RDS + scripts de carga
# y metricas. Se construye desde la carpeta que contiene todos los repos:
#
#   docker build --platform linux/amd64 -f infra-eda/despliegue/tools/Dockerfile \
#     -t <usuario>/solventa-tools:eda .
FROM postgres:16-alpine

COPY ms-cotizacion/database/init.sql /sql/cotizacion.sql
COPY ms-catalogo/database/init.sql   /sql/catalogo.sql
COPY ms-identidad/database/init.sql  /sql/identidad.sql
COPY infra-eda/experimento/carga-originaciones.js /experimento/carga-originaciones.js
COPY infra-eda/experimento/metricas.sql           /experimento/metricas.sql
COPY infra-eda/despliegue/tools/init-bd.sh        /init-bd.sh

ENTRYPOINT ["/bin/sh", "/init-bd.sh"]
