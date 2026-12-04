--
-- BD Antifraude · esquema del microservicio antifraude (sprint 3, EDA).
--
-- ASR de seguridad/deteccion (Martin). Este servicio NO existia en el monolito
-- ni en el sprint 2: nace del ASR de deteccion de sondeo de alcance, asi que no
-- hay nada que extraer de database/solventa.sql.
--
-- No hay llaves foraneas hacia otros servicios: "socio_id" es una columna de id
-- suelta (el socio vive en Distribucion, en Redis).
--
-- Todo es IF NOT EXISTS / ON CONFLICT DO NOTHING: se puede correr varias veces.
--

CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA public;

--
-- processed_events: idempotencia de la entrega at-least-once de SQS.
--
-- El consumidor inserta aqui ANTES de contar el rechazo en la ventana. Si el
-- INSERT choca, el evento ya se conto y el mensaje se descarta.
--
CREATE TABLE IF NOT EXISTS public.processed_events (
    event_id uuid NOT NULL,
    tipo character varying(120) NOT NULL,
    socio_id character varying NOT NULL,
    correlation_id character varying(64) NOT NULL,
    procesado_en timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT "PK_processed_events" PRIMARY KEY (event_id)
);

CREATE INDEX IF NOT EXISTS idx_processed_events_socio
    ON public.processed_events (socio_id);

--
-- incidentes: UMBRAL_RECHAZOS rechazos del mismo socio en VENTANA_SEGUNDOS.
--
-- "socio_id" es character varying y no uuid a proposito, igual que en
-- eventos_auditoria: el socio que sondea puede mandar un id con cualquier
-- forma, y ese intento tambien se registra.
--
-- correlation_ids guarda el correlationId de TODOS los rechazos de la ventana:
-- es la trazabilidad que mide el ASR (100 % de los rechazos del patron
-- vinculados al incidente).
--
-- La medida del ASR sale de (detectado_en - decimo_rechazo_en); el resto del
-- presupuesto, hasta la escritura de la blocklist, sale del log de Distribucion.
--
CREATE TABLE IF NOT EXISTS public.incidentes (
    id uuid DEFAULT public.uuid_generate_v4() NOT NULL,
    socio_id character varying NOT NULL,
    tipo character varying(40) NOT NULL,
    conteo_rechazos integer NOT NULL,
    ventana_segundos integer NOT NULL,
    correlation_ids text[] NOT NULL,
    primer_rechazo_en timestamptz NOT NULL,
    decimo_rechazo_en timestamptz NOT NULL,
    detectado_en timestamptz NOT NULL,
    bloqueo_ttl_segundos integer NOT NULL,
    detector character varying(64) NOT NULL,
    evento_bloqueo_id uuid NOT NULL,
    publicado_en timestamptz,
    CONSTRAINT "PK_incidentes" PRIMARY KEY (id)
);

-- Los nombres coinciden con los @Index de la entidad para que synchronize no
-- cree indices duplicados.
CREATE INDEX IF NOT EXISTS idx_incidentes_socio
    ON public.incidentes (socio_id);
CREATE INDEX IF NOT EXISTS idx_incidentes_decimo
    ON public.incidentes (decimo_rechazo_en);

--
-- Sin datos semilla: un incidente sembrado seria un falso positivo en la
-- consulta de verificacion del experimento ("0 falsos positivos").
--
