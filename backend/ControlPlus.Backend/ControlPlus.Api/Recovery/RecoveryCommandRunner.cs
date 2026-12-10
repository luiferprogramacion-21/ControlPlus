using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using ControlPlus.Infrastructure.Backups;
using ControlPlus.Infrastructure.Persistence.Official;
using Microsoft.EntityFrameworkCore.Migrations;

namespace ControlPlus.Api.Recovery;

/// <summary>Local recovery utilities. These commands never start the API or open a database connection.</summary>
public static class RecoveryCommandRunner
{
    public const string EnabledEnvironmentVariable = "CONTROLPLUS_RECOVERY_ENABLED";
    public const long MaximumBackupBytes = 1_073_741_824;
    public static bool IsRecoveryCommand(IReadOnlyList<string> arguments) => arguments.Count == 1
        && arguments[0] is "--recovery-info" or "--prepare-backup";

    public static async Task<int> RunAsync(IReadOnlyList<string> arguments, string? enabled,
        TextReader input, TextWriter output, CancellationToken cancellationToken = default)
    {
        if (!IsRecoveryCommand(arguments)) return await FailAsync(output, "RECOVERY_COMMAND_REJECTED");
        if (arguments[0] == "--recovery-info")
        {
            var migrations = typeof(OfficialControlPlusDbContext).Assembly.GetTypes()
                .Select(type => type.GetCustomAttribute<MigrationAttribute>()?.Id)
                .Where(id => id is not null).OrderBy(id => id, StringComparer.Ordinal).ToArray();
            await output.WriteLineAsync(JsonSerializer.Serialize(new
            {
                code = "RECOVERY_INFO_OK",
                productVersion = typeof(RecoveryCommandRunner).Assembly.GetName().Version!.ToString(3),
                expectedMigrations = migrations
            }));
            return 0;
        }
        if (enabled != "true") return await FailAsync(output, "RECOVERY_COMMAND_DISABLED");
        byte[]? bytes = null;
        byte[]? plain = null;
        string? createdOutput = null;
        try
        {
            var buffer = new char[65_537];
            var count = 0;
            while (count < buffer.Length)
            {
                var read = await input.ReadAsync(buffer.AsMemory(count), cancellationToken);
                if (read == 0) break;
                count += read;
            }
            if (count is 0 or > 65_536) return await FailAsync(output, "RECOVERY_REQUEST_INVALID");
            using var document = JsonDocument.Parse(new string(buffer, 0, count));
            if (document.RootElement.ValueKind != JsonValueKind.Object)
                return await FailAsync(output, "RECOVERY_REQUEST_INVALID");
            var properties = document.RootElement.EnumerateObject().ToArray();
            if (properties.Length != 3 || properties.Select(property => property.Name).Distinct(StringComparer.Ordinal).Count() != 3
                || properties.Any(property => property.Name is not ("source" or "output" or "passphrase")
                    || property.Value.ValueKind != JsonValueKind.String))
                return await FailAsync(output, "RECOVERY_REQUEST_INVALID");
            var source = document.RootElement.GetProperty("source").GetString()!;
            var destination = document.RootElement.GetProperty("output").GetString()!;
            var passphrase = document.RootElement.GetProperty("passphrase").GetString()!;
            if (!ValidPath(source, false) || !ValidPath(destination, true)
                || string.Equals(Path.GetFullPath(source), Path.GetFullPath(destination), StringComparison.OrdinalIgnoreCase))
                return await FailAsync(output, "RECOVERY_PATH_INVALID");
            var file = new FileInfo(source);
            if (!file.Exists || file.Length is <= 0 or > MaximumBackupBytes)
                return await FailAsync(output, "RECOVERY_BACKUP_INVALID");
            bytes = await File.ReadAllBytesAsync(source, cancellationToken);
            var encrypted = source.EndsWith(".dump.cpbk", StringComparison.OrdinalIgnoreCase);
            if (!encrypted && !source.EndsWith(".dump", StringComparison.OrdinalIgnoreCase))
                return await FailAsync(output, "RECOVERY_BACKUP_INVALID");
            plain = encrypted ? BackupCrypto.Decrypt(bytes, passphrase) : bytes;
            if (plain.Length < 5 || !plain.AsSpan(0, 5).SequenceEqual("PGDMP"u8))
                return await FailAsync(output, "RECOVERY_BACKUP_INVALID");
            await using (var stream = new FileStream(destination, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                createdOutput = destination;
                await stream.WriteAsync(plain, cancellationToken);
                await stream.FlushAsync(cancellationToken);
            }
            await output.WriteLineAsync(JsonSerializer.Serialize(new
            {
                code = "RECOVERY_BACKUP_PREPARED", sha256 = Convert.ToHexString(SHA256.HashData(plain)), bytes = plain.LongLength
            }));
            createdOutput = null;
            return 0;
        }
        catch (Exception exception) when (exception is CryptographicException or ArgumentException)
        { return await FailAsync(output, "RECOVERY_BACKUP_KEY_OR_FORMAT_INVALID"); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or JsonException)
        { return await FailAsync(output, "RECOVERY_BACKUP_UNAVAILABLE"); }
        finally
        {
            if (bytes is not null) CryptographicOperations.ZeroMemory(bytes);
            if (plain is not null && !ReferenceEquals(bytes, plain)) CryptographicOperations.ZeroMemory(plain);
            if (createdOutput is not null) { try { File.Delete(createdOutput); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
        }
    }

    private static bool ValidPath(string path, bool output)
    {
        if (!Path.IsPathFullyQualified(path) || path.Any(character => char.IsControl(character))) return false;
        var full = Path.GetFullPath(path);
        if (output)
        {
            if (File.Exists(full) || Directory.Exists(full)) return false;
            var temp = Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            var recovery = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "ControlPlus-Recovery")
                .TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            if (!full.StartsWith(temp, StringComparison.OrdinalIgnoreCase) && !full.StartsWith(recovery, StringComparison.OrdinalIgnoreCase)) return false;
            if (!Directory.Exists(Path.GetDirectoryName(full))) return false;
        }
        for (var current = full; !string.IsNullOrEmpty(current); current = Path.GetDirectoryName(current))
        {
            if ((File.Exists(current) || Directory.Exists(current)) && (File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0) return false;
        }
        return true;
    }

    private static async Task<int> FailAsync(TextWriter output, string code)
    {
        await output.WriteLineAsync(JsonSerializer.Serialize(new { code }));
        return 2;
    }
}
