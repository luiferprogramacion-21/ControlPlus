using System.Diagnostics;
using System.Runtime.Versioning;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text.Json;
using ControlPlus.Infrastructure.Backups;
using Microsoft.Extensions.Hosting.WindowsServices;
using Microsoft.Extensions.Options;
using Npgsql;

namespace ControlPlus.Api.Recovery;

public static class RecoveryWorker
{
    private static string StatusPath(Guid id) => Path.Combine(RegisteredRecovery.PrivateDirectory, $"{id:N}.state");

    public static string State(Guid id)
    {
        try
        {
            return File.ReadAllText(StatusPath(id)) switch
            {
                "completed" => "completed", "failed" => "failed", "rollback" => "rollback",
                "check" => "check", _ => "pending"
            };
        }
        catch (IOException) { return "pending"; }
    }

    public static bool Start(ConfirmedRecovery job)
    {
        if (!OperatingSystem.IsWindows() || !WindowsServiceHelpers.IsWindowsService()) return false;
        Directory.CreateDirectory(RegisteredRecovery.PrivateDirectory);
        using var child = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "--registered-recovery")
        {
            CreateNoWindow = true, UseShellExecute = false, RedirectStandardInput = true,
            WorkingDirectory = AppContext.BaseDirectory
        });
        if (child is null) return false;
        child.StandardInput.Write(JsonSerializer.Serialize(job));
        child.StandardInput.Close();
        return true;
    }

    internal static async Task PreserveOwnerModulesAsync(NpgsqlConnectionStringBuilder candidate,
        string operationDatabase, Guid installationId, CancellationToken ct)
    {
        var current = new NpgsqlConnectionStringBuilder(candidate.ConnectionString) { Database = operationDatabase };
        await using var operation = new NpgsqlConnection(current.ConnectionString);
        await operation.OpenAsync(ct);
        await using var read = new NpgsqlCommand("""
            SELECT creditos_pausados, apartados_pausados FROM configuracion.instalacion
            WHERE activo AND id = $1
            """, operation);
        read.Parameters.AddWithValue(installationId);
        await using var state = await read.ExecuteReaderAsync(ct);
        if (!await state.ReadAsync(ct)) throw new InvalidDataException("La instalación activa cambió.");

        await using var restored = new NpgsqlConnection(candidate.ConnectionString);
        await restored.OpenAsync(ct);
        await using var update = new NpgsqlCommand("""
            UPDATE configuracion.instalacion
            SET creditos_pausados = $1, apartados_pausados = $2, version = version + 1
            WHERE activo AND id = $3
            """, restored);
        update.Parameters.AddWithValue(state.GetBoolean(0));
        update.Parameters.AddWithValue(state.GetBoolean(1));
        update.Parameters.AddWithValue(installationId);
        if (await update.ExecuteNonQueryAsync(ct) != 1)
            throw new InvalidDataException("La instalación de la copia cambió.");
    }

    [SupportedOSPlatform("windows")]
    public static async Task<int> RunAsync()
    {
        using var identity = WindowsIdentity.GetCurrent();
        if (!identity.IsSystem || !Console.IsInputRedirected) return 1;
        var job = await JsonSerializer.DeserializeAsync<ConfirmedRecovery>(Console.OpenStandardInput());
        if (job is null) return 1;
        var status = StatusPath(job.Id);
        using var service = new ServiceController("ControlPlus");
        var stopped = false;
        var swapped = false;
        uint current = 0, candidate = 0;
        var config = new ConfigurationBuilder().AddJsonFile(Path.Combine(RegisteredRecovery.PrivateDirectory, "..", "api-secrets.json")).Build();
        var connection = new NpgsqlConnectionStringBuilder(config.GetConnectionString("ControlPlusRecovery")) { Pooling = false };
        var database = new NpgsqlConnectionStringBuilder(config.GetConnectionString("ControlPlusDb")).Database!;
        FileStream? exclusive = null;
        try
        {
            exclusive = new FileStream(Path.Combine(RegisteredRecovery.PrivateDirectory, "operation.lock"),
                FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(20));
            await using var db = new NpgsqlConnection(connection.ConnectionString);
            await db.OpenAsync(deadline.Token);
            await using var ids = new NpgsqlCommand("SELECT oid FROM pg_database WHERE datname=$1", db);
            ids.Parameters.AddWithValue(database);
            current = (uint)(await ids.ExecuteScalarAsync(deadline.Token))!;
            ids.Parameters[0].Value = database + "_candidata";
            candidate = (uint)(await ids.ExecuteScalarAsync(deadline.Token))!;
            await RegisteredRecovery.LoadCandidateAsync(config, job, deadline.Token);
            var app = new NpgsqlConnectionStringBuilder(config.GetConnectionString("ControlPlusDb"))
                { Database = database + "_candidata", Pooling = false };
            await using (var check = new NpgsqlConnection(app.ConnectionString))
            {
                await check.OpenAsync(deadline.Token);
                if (await RegisteredRecovery.ReadSummaryAsync(check, job.Source.InstallationId, deadline.Token) != job.Summary)
                    throw new InvalidDataException();
            }
            service.Stop();
            stopped = true;
            service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(60));
            var settings = new BackupOptions { StagingDirectory = Path.Combine(RegisteredRecovery.PrivateDirectory, job.Id.ToString("N")) };
            var backup = new PgDumpBackupEngine(Options.Create(settings), config);
            var safety = await backup.DumpAsync($"controlplus-{DateTime.UtcNow:yyyyMMddTHHmmssZ}-RECUPERACION.dump", deadline.Token);
            if (!safety.Verified) throw new InvalidDataException();
            await PreserveOwnerModulesAsync(app, database, job.Source.InstallationId, deadline.Token);
            await SwapAsync(current, candidate);
            swapped = true;
            await RestartAsync();
            File.WriteAllText(status, "completed");
            return 0;
        }
        catch (Exception)
        {
            var result = "failed";
            try
            {
                if (swapped)
                {
                    service.Refresh();
                    if (service.Status == ServiceControllerStatus.Running) service.Stop();
                    service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(60));
                    await SwapAsync(candidate, current);
                    result = "rollback";
                }
                if (stopped) await RestartAsync();
            }
            catch (Exception) { result = "check"; }
            File.WriteAllText(status, result);
            return 1;
        }

        finally { exclusive?.Dispose(); }

        async Task SwapAsync(uint before, uint after)
        {
            await using var db = new NpgsqlConnection(connection.ConnectionString);
            await db.OpenAsync();
            await using var cmd = new NpgsqlCommand("SELECT controlplus_recuperacion.intercambiar($1,$2)", db);
            cmd.Parameters.AddWithValue(NpgsqlTypes.NpgsqlDbType.Oid, before);
            cmd.Parameters.AddWithValue(NpgsqlTypes.NpgsqlDbType.Oid, after);
            await cmd.ExecuteNonQueryAsync();
        }

        async Task RestartAsync()
        {
            service.Start();
            service.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(60));
            using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(4) };
            for (var attempt = 0; attempt < 30; attempt++)
            {
                try
                {
                    using var response = await client.GetAsync("http://127.0.0.1:5000/api/health/database");
                    if (response.IsSuccessStatusCode) return;
                }
                catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { }
                await Task.Delay(2000);
            }
            throw new System.TimeoutException();
        }
    }
}
