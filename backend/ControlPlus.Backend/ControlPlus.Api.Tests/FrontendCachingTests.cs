using System.Net;
using ControlPlus.Api.Security;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace ControlPlus.Api.Tests;

/// <summary>
/// Prueba del usuario del 28/11/2026: después de instalar, Edge seguía mostrando la pantalla anterior porque
/// index.html no decía cómo guardarlo. La pantalla se revalida siempre; solo los archivos con huella se guardan.
/// </summary>
public sealed class FrontendCachingTests : IDisposable
{
    private readonly string webRoot = Directory.CreateTempSubdirectory("controlplus-frontend-").FullName;

    [Theory]
    [InlineData("main-3V4SHFPH.js", FrontendCaching.Immutable)]
    [InlineData("chunk-CHGlFU1V.js", FrontendCaching.Immutable)]
    [InlineData("styles-XWEBB6XU.css", FrontendCaching.Immutable)]
    [InlineData("index.html", FrontendCaching.Revalidate)]
    [InlineData("controlplus.ico", FrontendCaching.Revalidate)]
    [InlineData("controlplus-logo.png", FrontendCaching.Revalidate)]
    [InlineData("controlplus-logo-white.png", FrontendCaching.Revalidate)]
    public void CacheControl_DependsOnWhetherTheNameCarriesAHash(string fileName, string expected) =>
        Assert.Equal(expected, FrontendCaching.CacheControlFor(fileName));

    [Fact]
    public async Task InstalledScreen_IsRevalidated_AndHashedFilesAreKept()
    {
        File.WriteAllText(Path.Combine(webRoot, "index.html"), "<!doctype html><title>ControlPlus</title>");
        File.WriteAllText(Path.Combine(webRoot, "main-3V4SHFPH.js"), "console.log('ok');");
        File.WriteAllBytes(Path.Combine(webRoot, "controlplus-logo.png"), [0x89, 0x50, 0x4E, 0x47]);
        await using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.UseEnvironment("Testing");
            builder.UseWebRoot(webRoot);
            builder.UseSetting("ConnectionStrings:ControlPlusDb", "Host=127.0.0.1;Database=unused;Username=unused;Password=unused");
            builder.UseSetting("Installation:MasterKey", new string('m', 32));
            builder.UseSetting("Jwt:Issuer", "frontend-caching-tests");
            builder.UseSetting("Jwt:Audience", "frontend-caching-client");
            builder.UseSetting("Jwt:SigningKey", new string('j', 64));
        });
        using var client = factory.CreateClient(new WebApplicationFactoryClientOptions
        {
            AllowAutoRedirect = false,
            BaseAddress = new Uri("https://localhost")
        });

        await AssertCacheControl(client, "/", FrontendCaching.Revalidate);
        await AssertCacheControl(client, "/operacion/ventas", FrontendCaching.Revalidate);
        await AssertCacheControl(client, "/main-3V4SHFPH.js", FrontendCaching.Immutable);
        await AssertCacheControl(client, "/controlplus-logo.png", FrontendCaching.Revalidate);
    }

    public void Dispose() => Directory.Delete(webRoot, recursive: true);

    private static async Task AssertCacheControl(HttpClient client, string path, string expected)
    {
        using var response = await client.GetAsync(path);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(expected, response.Headers.NonValidated["Cache-Control"].ToString());
    }
}
