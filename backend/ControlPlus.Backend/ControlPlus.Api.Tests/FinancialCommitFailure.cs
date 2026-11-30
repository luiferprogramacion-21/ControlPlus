using ControlPlus.Tests;
using Npgsql;
using Xunit;

namespace ControlPlus.Api.Tests;

internal static class FinancialCommitFailure
{
    // Each fixture owns a disposable database. A sequence proves the deferred trigger actually ran.
    public static async Task VerifyAsync(LocalPostgresDatabase database, Func<Task<HttpResponseMessage>> send)
    {
        await using var connection = new NpgsqlConnection(database.GetConnectionString());
        await connection.OpenAsync();
        await using var setup = new NpgsqlCommand("""
            CREATE TEMP TABLE financial_baseline (schema_name name, table_name name, rows_json jsonb);
            CREATE FUNCTION pg_temp.financial_snapshot() RETURNS TABLE(schema_name name, table_name name, rows_json jsonb)
            LANGUAGE plpgsql AS $$
            DECLARE t record;
            BEGIN
                FOR t IN SELECT schemaname, tablename FROM pg_tables
                    WHERE schemaname IN ('ventas','caja','compras','catalogo','auditoria')
                    ORDER BY schemaname, tablename
                LOOP
                    RETURN QUERY EXECUTE format(
                        'SELECT %L::name, %L::name, coalesce(jsonb_agg(to_jsonb(r) ORDER BY to_jsonb(r)), ''[]''::jsonb) FROM %I.%I r',
                        t.schemaname,t.tablename,t.schemaname,t.tablename);
                END LOOP;
            END $$;
            INSERT INTO financial_baseline SELECT * FROM pg_temp.financial_snapshot();
            CREATE SEQUENCE public.test_financial_failure;
            CREATE FUNCTION public.test_financial_abort() RETURNS trigger LANGUAGE plpgsql AS $$
            BEGIN
                PERFORM nextval('public.test_financial_failure');
                RAISE EXCEPTION 'forced financial commit failure' USING ERRCODE = '23514';
            END $$;
            CREATE CONSTRAINT TRIGGER test_financial_abort AFTER INSERT OR UPDATE ON auditoria.operacion_idempotente
            DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.test_financial_abort();
            """, connection);
        await setup.ExecuteNonQueryAsync();
        try
        {
            using var failed = await send();
            Assert.False(failed.IsSuccessStatusCode);
            await using var check = new NpgsqlCommand("SELECT is_called FROM public.test_financial_failure", connection);
            Assert.Equal(true, await check.ExecuteScalarAsync());
            check.CommandText = """
                SELECT schema_name || '.' || table_name FROM
                (SELECT * FROM pg_temp.financial_snapshot() EXCEPT SELECT * FROM financial_baseline) changes
                """;
            Assert.Null(await check.ExecuteScalarAsync());
        }
        finally
        {
            await using var remove = new NpgsqlCommand("DROP TRIGGER test_financial_abort ON auditoria.operacion_idempotente", connection);
            await remove.ExecuteNonQueryAsync();
        }
    }
}
