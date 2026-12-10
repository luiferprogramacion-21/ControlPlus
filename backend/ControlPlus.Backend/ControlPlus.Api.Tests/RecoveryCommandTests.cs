using System.Text;
using System.Text.Json;
using ControlPlus.Api.Recovery;
using ControlPlus.Infrastructure.Backups;
using Xunit;

namespace ControlPlus.Api.Tests;

public sealed class RecoveryCommandTests
{
    [Fact]
    public async Task RecoveryInfo_ReadsOrderedMigrationCatalogWithoutConfigurationOrDatabase()
    {
        using var output = new StringWriter();
        Assert.Equal(0, await RecoveryCommandRunner.RunAsync(["--recovery-info"], null, new StringReader(""), output));
        using var body = JsonDocument.Parse(output.ToString());
        var ids = body.RootElement.GetProperty("expectedMigrations").EnumerateArray().Select(item => item.GetString()).ToArray();
        Assert.Equal(39, ids.Length);
        Assert.Equal(ids.OrderBy(id => id, StringComparer.Ordinal), ids);
        Assert.Equal("20261124020000_ClosedShiftPaymentCorrectionV1", ids[^1]);
        Assert.Matches(@"^[0-9]{2}\.[0-9]{2}\.[0-9]{2}$", body.RootElement.GetProperty("productVersion").GetString()!);
    }

    [Fact]
    public async Task PreparingEncryptedBackup_AuthenticatesContentAndPreservesInputAndExistingFiles()
    {
        var folder = Path.Combine(Path.GetTempPath(), "ControlPlus-RecoveryCli-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            var plain = Encoding.UTF8.GetBytes("PGDMP representative archive checked again with pg_restore by the recovery worker");
            var encrypted = BackupCrypto.Encrypt(plain, "Clave ficticia de recuperación");
            var source = Path.Combine(folder, "controlplus-fixture.dump.cpbk");
            var destination = Path.Combine(folder, "prepared.dump");
            await File.WriteAllBytesAsync(source, encrypted);
            async Task<(int Exit, string Body)> Run(string passphrase)
            {
                using var output = new StringWriter();
                var json = JsonSerializer.Serialize(new { source, output = destination, passphrase });
                return (await RecoveryCommandRunner.RunAsync(["--prepare-backup"], "true", new StringReader(json), output), output.ToString());
            }
            var wrong = await Run("Otra contraseña ficticia");
            Assert.Equal(2, wrong.Exit);
            Assert.False(File.Exists(destination));
            Assert.DoesNotContain("Otra contraseña", wrong.Body);
            var valid = await Run("Clave ficticia de recuperación");
            Assert.Equal(0, valid.Exit);
            Assert.Equal(plain, await File.ReadAllBytesAsync(destination));
            Assert.Equal(encrypted, await File.ReadAllBytesAsync(source));
            var overwrite = await Run("Clave ficticia de recuperación");
            Assert.Equal(2, overwrite.Exit);
            Assert.Equal(plain, await File.ReadAllBytesAsync(destination));
        }
        finally { Directory.Delete(folder, true); }
    }

    [Theory]
    [InlineData(null, "{}")]
    [InlineData("false", "{}")]
    [InlineData("true", "{\"source\":\"secret\",\"output\":\"secret\",\"passphrase\":\"secret\",\"extra\":\"secret\"}")]
    [InlineData("true", "[]")]
    [InlineData("true", "{\"source\":1,\"output\":\"x\",\"passphrase\":\"secret\"}")]
    public async Task Prepare_RejectsUnexpectedRequestWithoutDisclosingValues(string? enabled, string json)
    {
        using var output = new StringWriter();
        Assert.Equal(2, await RecoveryCommandRunner.RunAsync(["--prepare-backup"], enabled, new StringReader(json), output));
        Assert.DoesNotContain("secret", output.ToString());
    }
}
