using System.Reflection;
using ControlPlus.Application.Backups;
using ControlPlus.Infrastructure.Backups;
using ControlPlus.Infrastructure.Persistence.Official;
using Microsoft.EntityFrameworkCore.Migrations;
using Microsoft.Extensions.Options;
using Npgsql;

namespace ControlPlus.Api.Recovery;

public sealed record RecoverySource(Guid CopyId, string Path, string Hash, bool Encrypted, Guid InstallationId);
public sealed record RecoverySummary(string Business, long Products, long Sales, DateTimeOffset? LatestSale);
public sealed record ConfirmedRecovery(Guid Id, Guid Actor, RecoverySource Source, RecoverySummary Summary);

public static class RegisteredRecovery
{
    private const string Schemas = "('public','auditoria','caja','catalogo','compras','configuracion','seguridad','ventas')";
    private const string Inventory = """
        SELECT n.nspname::text, c.relname::text, c.relkind::text,
               coalesce((SELECT string_agg(a.attname || ':' || format_type(a.atttypid,a.atttypmod) || ':' || a.attgenerated::text, ',' ORDER BY a.attnum)
                         FROM pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped),'')
          FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
         WHERE c.relkind IN ('r','S','p') AND n.nspname IN
        """ + " " + Schemas + " ORDER BY n.nspname COLLATE \"C\", c.relname COLLATE \"C\"";
    private sealed record Relation(string Schema, string Name, string Kind, string Columns)
    {
        public string Qualified => Quote(Schema) + "." + Quote(Name);
        private static string Quote(string value) => "\"" + value.Replace("\"", "\"\"") + "\"";
    }

    public static string PrivateDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "ControlPlus", "recuperacion");

    public static async Task<RecoverySummary> ReadSummaryAsync(NpgsqlConnection db, Guid installation, CancellationToken ct)
    {
        var expected = typeof(OfficialControlPlusDbContext).Assembly.GetTypes().Select(t => t.GetCustomAttribute<MigrationAttribute>()?.Id)
            .OfType<string>().Order(StringComparer.Ordinal).ToArray();
        await using (var history = new NpgsqlCommand("SELECT array_agg(\"MigrationId\"::text ORDER BY \"MigrationId\") FROM public.\"__EFMigrationsHistory\"", db))
            if (await history.ExecuteScalarAsync(ct) is not string[] actual || !actual.SequenceEqual(expected))
                throw new BackupStepException("La estructura de la copia no coincide con la versión instalada.");
        const string sql = """
            SELECT nombre_comercial, (SELECT count(*) FROM catalogo.producto),
                   (SELECT count(*) FROM ventas.venta), (SELECT max(fecha_hora) FROM ventas.venta)
            FROM configuracion.establecimiento
            WHERE (SELECT count(*) FROM configuracion.instalacion WHERE activo)=1
              AND EXISTS (SELECT FROM configuracion.instalacion WHERE activo AND id=$1)
              AND EXISTS (SELECT FROM seguridad.usuario u JOIN seguridad.usuario_rol ur ON ur.usuario_id=u.id
                          JOIN seguridad.rol r ON r.id=ur.rol_id
                          WHERE u.activo AND u.bloqueo_hasta IS NULL AND r.codigo='ADMINISTRADOR')
            """;
        await using var cmd = new NpgsqlCommand(sql, db);
        cmd.Parameters.AddWithValue(installation);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) throw new BackupStepException("Comprueba que la copia sea de esta instalación y tenga un Administrador activo.");
        var result = new RecoverySummary(reader.GetString(0), reader.GetInt64(1), reader.GetInt64(2),
            reader.IsDBNull(3) ? null : reader.GetFieldValue<DateTime>(3).ToUniversalTime());
        if (await reader.ReadAsync(ct)) throw new BackupStepException("La copia contiene más de un establecimiento.");
        return result;
    }

    public static async Task<RecoverySummary> PreviewAsync(IConfiguration config, RecoverySource source, CancellationToken ct)
    {
        RecoverySummary? summary = null;
        await ReadAsync(config, source, async (database, token) =>
            summary = await ReadSummaryAsync(database, source.InstallationId, token), ct);
        return summary!;
    }

    private static async Task ReadAsync(IConfiguration config, RecoverySource source,
        Func<NpgsqlConnection, CancellationToken, Task> read, CancellationToken ct)
    {
        var options = config.GetSection("Backup").Get<BackupOptions>() ?? new BackupOptions();
        var engine = new PgDumpBackupEngine(Options.Create(options), config);
        var result = await engine.ReadVerifiedCopyAsync(source.Path, source.Encrypted, source.Hash, read, ct);
        if (!result.ApplicationVerified || !result.IntegrityVerified)
            throw new BackupStepException(result.Error ?? "La copia no superó la comprobación.");
    }

    public static async Task LoadCandidateAsync(IConfiguration config, ConfirmedRecovery job, CancellationToken ct)
    {
        var operation = new NpgsqlConnectionStringBuilder(config.GetConnectionString("ControlPlusDb"));
        var worker = new NpgsqlConnectionStringBuilder(config.GetConnectionString("ControlPlusRecovery"));
        if (worker.Username != "controlplus_recovery" || worker.Database != "postgres" ||
            worker.Host != "127.0.0.1" || operation.Host != worker.Host || worker.Port != operation.Port ||
            !(operation.Database == "controlplus" || System.Text.RegularExpressions.Regex.IsMatch(operation.Database ?? "", "^controlplus_test_[0-9a-f]{32}$")))
            throw new BackupStepException("La instalación necesita preparar los permisos de recuperación.");
        worker.Database = operation.Database + "_candidata";
        worker.Pooling = false;
        await ReadAsync(config, job.Source, async (source, token) =>
        {
            if (await ReadSummaryAsync(source, job.Source.InstallationId, token) != job.Summary)
                throw new BackupStepException("La copia cambió. Vuelve a revisar el resumen.");
            var prepare = await File.ReadAllTextAsync(Path.Combine(AppContext.BaseDirectory, "recovery", "Prepare-RecoveredDatabase.sql"), token);
            prepare = prepare.Replace("{{NEW_COMPUTER}}", "false").Replace("{{RECEIPT_ID}}", job.Id.ToString("N"))
                .Replace("por un Administrador de Windows", $"por el Administrador de ControlPlus {job.Actor:D}");
            await using (var stamp = new NpgsqlCommand(prepare, source)) await stamp.ExecuteNonQueryAsync(token);
            await using var candidate = new NpgsqlConnection(worker.ConnectionString);
            await candidate.OpenAsync(token);
            await using var tx = await candidate.BeginTransactionAsync(token);
            var relations = await RelationsAsync(source, token);
            if (!relations.SequenceEqual(await RelationsAsync(candidate, token)) || relations.Any(r => r.Kind == "p"))
                throw new BackupStepException("La estructura de datos de la copia y la candidata es diferente.");
            await LoadAsync(candidate, "iniciar", "", "", "null", token);
            foreach (var r in relations)
            {
                var sql = r.Kind == "S" ? $"SELECT json_build_object('last_value',last_value,'is_called',is_called)::text FROM {r.Qualified}"
                    : $"SELECT row_to_json(t)::text FROM {r.Qualified} t";
                await using var select = new NpgsqlCommand(sql, source);
                await using var rows = await select.ExecuteReaderAsync(token);
                var batch = new List<string>(128);
                while (await rows.ReadAsync(token))
                {
                    var row = rows.GetString(0);
                    if (r.Kind == "S") await LoadAsync(candidate, "secuencia", r.Schema, r.Name, row, token);
                    else
                    {
                        batch.Add(row);
                        if (batch.Count == 128) await FlushAsync();
                    }
                }
                if (batch.Count > 0) await FlushAsync();
                async Task FlushAsync()
                {
                    await LoadAsync(candidate, "filas", r.Schema, r.Name, "[" + string.Join(',', batch) + "]", token);
                    batch.Clear();
                }
            }
            await tx.CommitAsync(token);
        }, ct);
    }

    private static async Task<List<Relation>> RelationsAsync(NpgsqlConnection db, CancellationToken ct)
    {
        await using var cmd = new NpgsqlCommand(Inventory, db);
        await using var rows = await cmd.ExecuteReaderAsync(ct);
        var list = new List<Relation>();
        while (await rows.ReadAsync(ct)) list.Add(new(rows.GetString(0), rows.GetString(1), rows.GetString(2), rows.GetString(3)));
        return list;
    }

    private static async Task LoadAsync(NpgsqlConnection db, string action, string schema, string table, string data, CancellationToken ct)
    {
        await using var cmd = new NpgsqlCommand("SELECT controlplus_recuperacion.cargar($1,$2,$3,$4::jsonb)", db) { CommandTimeout = 300 };
        foreach (var item in new[] { action, schema, table, data }) cmd.Parameters.AddWithValue(item);
        await cmd.ExecuteNonQueryAsync(ct);
    }
}
