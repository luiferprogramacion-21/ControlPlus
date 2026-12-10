using System.IO.Compression;

namespace ControlPlus.Api.Recovery;

/// <summary>Empaqueta únicamente la herramienta publicada. Nunca incluye configuración o datos de la tienda.</summary>
public static class RecoveryKitBuilder
{
    public static IReadOnlyList<string> RequiredFiles { get; } = Array.AsReadOnly(new[]
    {
        "Recuperar.cmd", "Show-ControlPlusRecovery.ps1", "Recovery.Worker.ps1", "Recovery.Core.ps1",
        "Restore-AppPrivileges.sql", "Check-RestoredDatabase.sql", "Prepare-RecoveredDatabase.sql",
        "helpers/Install-ControlPlus.Core.ps1", "helpers/Install-ControlPlus.PostgreSql.ps1",
        "helpers/Install-ControlPlus.PublishedService.ps1", "helpers/Set-ControlPlusBrowser.ps1",
        "controlplus-logo.png"
    });

    public static byte[] Create(string directory)
    {
        var root = Path.GetFullPath(directory);
        if (!Directory.Exists(root) || File.GetAttributes(root).HasFlag(FileAttributes.ReparsePoint))
            throw new IOException("Recovery tool unavailable.");
        using var output = new MemoryStream();
        using (var archive = new ZipArchive(output, ZipArchiveMode.Create, leaveOpen: true))
        {
            long total = 0;
            foreach (var relative in RequiredFiles)
            {
                var path = Path.Combine(root, relative.Replace('/', Path.DirectorySeparatorChar));
                for (var current = path; !string.Equals(current, root, StringComparison.OrdinalIgnoreCase);
                     current = Path.GetDirectoryName(current)!)
                    if (File.GetAttributes(current).HasFlag(FileAttributes.ReparsePoint))
                        throw new IOException("Recovery tool unavailable.");
                var file = new FileInfo(path);
                total += file.Length;
                if (file.Length > 5_000_000 || total > 15_000_000) throw new IOException("Recovery tool unavailable.");
                archive.CreateEntryFromFile(path, relative, CompressionLevel.Optimal);
            }
        }
        return output.ToArray();
    }
}
