using System.IO.Compression;
using System.Text;
using ControlPlus.Api.Recovery;
using Xunit;

namespace ControlPlus.Api.Tests;

public sealed class RecoveryKitBuilderTests : IDisposable
{
    private readonly string root = Path.Combine(Path.GetTempPath(), "controlplus_recovery_kit_" + Guid.NewGuid().ToString("N"));

    public RecoveryKitBuilderTests()
    {
        Directory.CreateDirectory(root);
        foreach (var relative in RecoveryKitBuilder.RequiredFiles)
        {
            var path = Path.Combine(root, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, "fixture: " + relative);
        }
    }

    [Fact]
    public void KitContainsOnlyTheExplicitPublicToolFiles()
    {
        File.WriteAllText(Path.Combine(root, "api-secrets.json"), "private fixture");
        File.WriteAllText(Path.Combine(root, "backup.dump"), "commercial fixture");
        using var zip = new ZipArchive(new MemoryStream(RecoveryKitBuilder.Create(root)), ZipArchiveMode.Read);
        Assert.Equal(RecoveryKitBuilder.RequiredFiles.Order(), zip.Entries.Select(x => x.FullName).Order());
        Assert.All(zip.Entries, entry =>
        {
            using var reader = new StreamReader(entry.Open(), Encoding.UTF8);
            Assert.Equal("fixture: " + entry.FullName, reader.ReadToEnd());
        });
    }

    [Fact]
    public void MissingOrOversizedToolFailsInsteadOfDeliveringAnIncompleteKit()
    {
        var required = Path.Combine(root, "Recovery.Worker.ps1");
        File.Delete(required);
        Assert.ThrowsAny<IOException>(() => RecoveryKitBuilder.Create(root));
        File.WriteAllBytes(required, new byte[5_000_001]);
        Assert.Throws<IOException>(() => RecoveryKitBuilder.Create(root));
    }

    public void Dispose() => Directory.Delete(root, recursive: true);
}
