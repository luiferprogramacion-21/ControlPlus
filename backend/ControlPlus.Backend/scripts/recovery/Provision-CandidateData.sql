-- Se instala con la misma definición en el par de bases. Sólo funciona en la candidata.
-- El usuario de servicio sólo recibe EXECUTE. El propietario de la función no puede iniciar sesión.
\set ON_ERROR_STOP on
BEGIN;
DO $guard$
BEGIN
    IF current_database() !~ '^(controlplus|controlplus_test_[0-9a-f]{32})(_candidata)?$'
       OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname='controlplus_carga' AND NOT rolcanlogin AND NOT rolsuper)
       OR EXISTS (SELECT FROM pg_auth_members WHERE roleid='controlplus_carga'::regrole)
       OR EXISTS (SELECT FROM pg_namespace WHERE nspname='controlplus_recuperacion' AND nspowner<>current_user::regrole)
    THEN RAISE EXCEPTION 'RECOVERY_INVALID_OWNER'; END IF;
END
$guard$;
GRANT SET ON PARAMETER session_replication_role TO controlplus_carga;
CREATE SCHEMA IF NOT EXISTS controlplus_recuperacion;
REVOKE ALL ON SCHEMA controlplus_recuperacion FROM PUBLIC;
GRANT USAGE ON SCHEMA controlplus_recuperacion TO controlplus_recovery;
DO $grants$
DECLARE n text;
BEGIN
    FOREACH n IN ARRAY ARRAY['public','configuracion','auditoria','seguridad','caja','ventas','compras','catalogo']
    LOOP
        EXECUTE format('GRANT USAGE ON SCHEMA %I TO controlplus_carga', n);
        EXECUTE format('GRANT SELECT, INSERT, TRUNCATE ON ALL TABLES IN SCHEMA %I TO controlplus_carga', n);
        EXECUTE format('GRANT SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA %I TO controlplus_carga', n);
    END LOOP;
END
$grants$;
CREATE OR REPLACE FUNCTION controlplus_recuperacion.cargar(
    accion text, esquema text, objeto text, datos jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET session_replication_role = replica AS $body$
DECLARE
    tablas text;
    columnas text;
    permitidos constant text[] := ARRAY['public','configuracion','auditoria','seguridad','caja','ventas','compras','catalogo'];
BEGIN
    IF current_database() !~ '^(controlplus|controlplus_test_[0-9a-f]{32})_candidata$' THEN
        RAISE EXCEPTION 'RECOVERY_CANDIDATE_REQUIRED';
    END IF;
    IF accion = 'iniciar' THEN
        SELECT string_agg(format('%I.%I', n.nspname, c.relname), ', ' ORDER BY n.nspname, c.relname)
          INTO STRICT tablas FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
         WHERE n.nspname=ANY(permitidos) AND c.relkind='r';
        EXECUTE 'TRUNCATE TABLE ' || tablas;
        RETURN;
    END IF;
    IF esquema IS NULL OR NOT esquema=ANY(permitidos) THEN RAISE EXCEPTION 'RECOVERY_SCHEMA_INVALID'; END IF;
    IF accion='secuencia' AND EXISTS (
        SELECT FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
         WHERE n.nspname=esquema AND c.relname=objeto AND c.relkind='S') THEN
        PERFORM setval(format('%I.%I', esquema, objeto)::regclass,
                       (datos->>'last_value')::bigint, (datos->>'is_called')::boolean);
    ELSIF accion='filas' AND jsonb_typeof(datos)='array' THEN
        SELECT string_agg(format('%I', a.attname), ', ' ORDER BY a.attnum) INTO columnas
          FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute a ON a.attrelid=c.oid
         WHERE n.nspname=esquema AND c.relname=objeto AND c.relkind='r'
           AND a.attnum>0 AND NOT a.attisdropped AND a.attgenerated='';
        IF columnas IS NULL THEN RAISE EXCEPTION 'RECOVERY_TABLE_INVALID'; END IF;
        EXECUTE format('INSERT INTO %1$I.%2$I (%3$s) OVERRIDING SYSTEM VALUE SELECT %3$s FROM jsonb_populate_recordset(NULL::%1$I.%2$I,$1)',
                       esquema, objeto, columnas) USING datos;
    ELSE
        RAISE EXCEPTION 'RECOVERY_ACTION_INVALID';
    END IF;
END
$body$;
ALTER FUNCTION controlplus_recuperacion.cargar(text,text,text,jsonb) OWNER TO controlplus_carga;
REVOKE ALL ON FUNCTION controlplus_recuperacion.cargar(text,text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION controlplus_recuperacion.cargar(text,text,text,jsonb) TO controlplus_recovery;
COMMIT;
