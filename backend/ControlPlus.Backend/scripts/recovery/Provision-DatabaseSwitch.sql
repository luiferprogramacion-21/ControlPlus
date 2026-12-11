-- Ejecutar desde psql conectado a la base de mantenimiento postgres, como instalador.
-- operation_db y candidate_db son nombres de dos bases instaladas, no entradas de la API.
-- recovery_role es una cuenta existente del trabajador, sin privilegios de administración.
\set ON_ERROR_STOP on
BEGIN;
SELECT set_config('controlplus.operation_db', :'operation_db', true),
       set_config('controlplus.candidate_db', :'candidate_db', true),
       set_config('controlplus.recovery_role', :'recovery_role', true);
DO $install$
DECLARE
    active_db name := current_setting('controlplus.operation_db');
    candidate name := current_setting('controlplus.candidate_db');
    worker name := current_setting('controlplus.recovery_role');
    installer oid := current_user::regrole::oid;
BEGIN
    IF current_database() <> 'postgres' OR
       active_db::text !~ '^(controlplus|controlplus_test_[0-9a-f]{32})$' OR
       candidate::text <> active_db::text || '_candidata' OR
       NOT EXISTS (SELECT FROM pg_database WHERE datname = active_db AND NOT datistemplate) OR
       NOT EXISTS (SELECT FROM pg_database WHERE datname = candidate AND NOT datistemplate) OR
       NOT EXISTS (SELECT FROM pg_roles WHERE rolname = worker AND rolcanlogin AND NOT rolsuper
                   AND NOT rolcreaterole AND NOT rolcreatedb AND NOT rolreplication AND NOT rolbypassrls) THEN
        RAISE EXCEPTION 'RECOVERY_PROVISION_INVALID';
    END IF;
    IF EXISTS (SELECT FROM pg_namespace WHERE nspname = 'controlplus_recuperacion' AND nspowner <> installer) THEN
        RAISE EXCEPTION 'RECOVERY_SCHEMA_OWNER_INVALID';
    END IF;
END
$install$;
CREATE SCHEMA IF NOT EXISTS controlplus_recuperacion;
REVOKE ALL ON SCHEMA controlplus_recuperacion FROM PUBLIC;
CREATE TABLE IF NOT EXISTS controlplus_recuperacion.destino (
    unico boolean PRIMARY KEY CHECK (unico),
    operacion name NOT NULL,
    candidata name NOT NULL
);
INSERT INTO controlplus_recuperacion.destino VALUES (true, :'operation_db', :'candidate_db')
ON CONFLICT (unico) DO NOTHING;
DO $check$
BEGIN
    IF NOT EXISTS (SELECT FROM controlplus_recuperacion.destino
                   WHERE operacion::text = current_setting('controlplus.operation_db')
                     AND candidata::text = current_setting('controlplus.candidate_db')) THEN
        RAISE EXCEPTION 'RECOVERY_PROVISION_TARGET_CHANGED';
    END IF;
END
$check$;
-- Los OID fijan el sentido del intercambio. Reenviar una confirmación tras perder la
-- respuesta de COMMIT no vuelve a intercambiar las mismas bases.
CREATE OR REPLACE FUNCTION controlplus_recuperacion.intercambiar(actual_oid oid, candidata_oid oid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $swap$
DECLARE
    destino controlplus_recuperacion.destino%ROWTYPE;
    temporal name;
BEGIN
    SELECT * INTO STRICT destino FROM controlplus_recuperacion.destino WHERE unico FOR UPDATE;
    IF actual_oid = candidata_oid OR
       NOT EXISTS (SELECT FROM pg_database WHERE oid = actual_oid AND datname = destino.operacion) OR
       NOT EXISTS (SELECT FROM pg_database WHERE oid = candidata_oid AND datname = destino.candidata) THEN
        RAISE EXCEPTION 'RECOVERY_DATABASE_CHANGED';
    END IF;
    temporal := destino.operacion::text || '_intercambio';
    IF EXISTS (SELECT FROM pg_database WHERE datname = temporal) THEN
        RAISE EXCEPTION 'RECOVERY_SWAP_NAME_IN_USE';
    END IF;
    -- ALTER DATABASE rechaza sesiones activas. El trabajador ya detuvo el servicio.
    EXECUTE format('ALTER DATABASE %I RENAME TO %I', destino.operacion, temporal);
    EXECUTE format('ALTER DATABASE %I RENAME TO %I', destino.candidata, destino.operacion);
    EXECUTE format('ALTER DATABASE %I RENAME TO %I', temporal, destino.candidata);
END
$swap$;
REVOKE ALL ON FUNCTION controlplus_recuperacion.intercambiar(oid, oid) FROM PUBLIC;
GRANT USAGE ON SCHEMA controlplus_recuperacion TO :"recovery_role";
GRANT EXECUTE ON FUNCTION controlplus_recuperacion.intercambiar(oid, oid) TO :"recovery_role";
COMMIT;
