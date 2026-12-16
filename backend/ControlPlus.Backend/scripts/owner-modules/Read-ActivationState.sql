\set ON_ERROR_STOP on
BEGIN READ ONLY;
SELECT 'database|' || current_database();
SELECT CASE WHEN to_regclass('public."__EFMigrationsHistory"') IS NULL
  THEN $$SELECT 'history|absent'$$
  ELSE $$SELECT 'history|' || count(*) || '|' || coalesce(max("MigrationId"), '')
         FROM public."__EFMigrationsHistory"$$ END
\gexec
SELECT 'module_columns|' || count(*) FROM information_schema.columns
WHERE table_schema = 'configuracion' AND table_name = 'instalacion'
  AND column_name IN ('creditos_pausados', 'apartados_pausados');
ROLLBACK;
