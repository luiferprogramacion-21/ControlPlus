using System.Data.Common;
using System.Net;
using System.Reflection;
using System.Text.Json;
using ControlPlus.Api.Backups;
using ControlPlus.Api.Controllers;
using ControlPlus.Api.Printing;
using ControlPlus.Application.Security.Contracts;
using ControlPlus.Domain.Security.Enums;
using ControlPlus.Infrastructure.Persistence.Official;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Hosting;
using Xunit;

namespace ControlPlus.Api.Tests;

public sealed class HealthVersionTests
{
    [Fact]
    public async Task AnonymousHealth_ReturnsTheProductVersionWithoutOpeningTheDatabase()
    {
        const string unusedConnection =
            "Host=127.0.0.1;Port=1;Database=controlplus_test_health_version;Username=unused;Password=unused";
        var connectionGuard = new DenyDatabaseConnectionInterceptor();
        await using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.UseEnvironment("Testing");
            builder.UseSetting("ConnectionStrings:ControlPlusDb", unusedConnection);
            builder.UseSetting("Installation:MasterKey", new string('m', 32));
            builder.UseSetting("Jwt:Issuer", "health-version-tests");
            builder.UseSetting("Jwt:Audience", "health-version-client");
            builder.UseSetting("Jwt:SigningKey", new string('j', 64));
            builder.ConfigureTestServices(services =>
            {
                // La autorización puede construir repositorios. Se permite resolver el contexto,
                // pero ninguna conexión puede abrirse, ni siquiera contra este puerto descartado.
                foreach (var worker in services.Where(descriptor => descriptor.ServiceType == typeof(IHostedService)
                    && (descriptor.ImplementationType == typeof(PrintQueueWorker)
                        || descriptor.ImplementationType == typeof(BackupWorker))).ToArray())
                    services.Remove(worker);
                services.RemoveAll<OfficialControlPlusDbContext>();
                services.AddScoped(_ => new OfficialControlPlusDbContext(
                    new DbContextOptionsBuilder<OfficialControlPlusDbContext>()
                        .UseNpgsql(unusedConnection).AddInterceptors(connectionGuard).Options));
            });
        });
        using var client = factory.CreateClient();
        using var response = await client.GetAsync("/api/health");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(0, connectionGuard.Attempts);
        using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal("healthy", body.RootElement.GetProperty("status").GetString());
        Assert.Equal("ControlPlus.Api", body.RootElement.GetProperty("service").GetString());
        Assert.Equal(DisplayVersion(ReadProductVersion()), body.RootElement.GetProperty("version").GetString());
        Assert.InRange(body.RootElement.GetProperty("timestampUtc").GetDateTimeOffset(),
            DateTimeOffset.UtcNow.AddMinutes(-1), DateTimeOffset.UtcNow.AddMinutes(1));
    }

    [Fact]
    public void Assemblies_UseTheVersionDeclaredInTheFrontendPackage()
    {
        var productVersion = ReadProductVersion();
        foreach (var assembly in new[]
        {
            typeof(HealthController).Assembly, typeof(ActorContext).Assembly,
            typeof(RoleLevel).Assembly, typeof(OfficialControlPlusDbContext).Assembly
        })
        {
            Assert.Equal(productVersion + ".0", assembly.GetName().Version!.ToString());
            Assert.Equal(productVersion + ".0", assembly.GetCustomAttribute<AssemblyFileVersionAttribute>()!.Version);
            Assert.Equal(DisplayVersion(productVersion), assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion);
        }
    }

    private static string DisplayVersion(string version) => string.Join('.', version.Split('.').Select(part => part.PadLeft(2, '0')));

    private static string ReadProductVersion()
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            var package = Path.Combine(directory.FullName, "frontend", "package.json");
            if (!File.Exists(package)) continue;
            using var json = JsonDocument.Parse(File.ReadAllText(package));
            return json.RootElement.GetProperty("version").GetString()!;
        }
        throw new InvalidOperationException("No se encontró la fuente oficial frontend/package.json.");
    }

    private sealed class DenyDatabaseConnectionInterceptor : DbConnectionInterceptor
    {
        private int attempts;
        public int Attempts => attempts;

        public override InterceptionResult ConnectionOpening(DbConnection connection,
            ConnectionEventData eventData, InterceptionResult result)
        {
            Interlocked.Increment(ref attempts);
            throw new InvalidOperationException("La salud general no debe abrir la base de datos.");
        }

        public override ValueTask<InterceptionResult> ConnectionOpeningAsync(DbConnection connection,
            ConnectionEventData eventData, InterceptionResult result, CancellationToken cancellationToken = default)
        {
            Interlocked.Increment(ref attempts);
            throw new InvalidOperationException("La salud general no debe abrir la base de datos.");
        }
    }
}
