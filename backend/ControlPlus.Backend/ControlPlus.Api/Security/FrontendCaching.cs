using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Builder;

namespace ControlPlus.Api.Security;

/// <summary>
/// Cómo guarda el navegador la pantalla compilada (prueba del usuario del 28/11/2026). Sin estas cabeceras Edge
/// reutilizaba un index.html viejo y, después de instalar una versión nueva, seguía mostrando la anterior.
/// </summary>
public static partial class FrontendCaching
{
    /// <summary>Se pregunta siempre al servidor (responde 304 si no cambió): después de instalar se ve la versión nueva.</summary>
    public const string Revalidate = "no-cache";

    /// <summary>Los archivos con huella en el nombre nunca cambian: una versión nueva trae nombres nuevos.</summary>
    public const string Immutable = "public, max-age=31536000, immutable";

    /// <summary>index.html, íconos y logos se revalidan; los scripts y estilos con huella se guardan sin preguntar.</summary>
    public static string CacheControlFor(string fileName) => HashedAsset().IsMatch(fileName) ? Immutable : Revalidate;

    /// <summary>Opciones de los archivos de la pantalla, para los archivos y para la ruta de respaldo que devuelve index.html.</summary>
    public static StaticFileOptions Options() => new()
    {
        OnPrepareResponse = context => context.Context.Response.Headers.CacheControl = CacheControlFor(context.File.Name)
    };

    // Angular nombra así lo que compila: main-3V4SHFPH.js, chunk-CHGlFU1V.js, styles-XWEBB6XU.css.
    [GeneratedRegex(@"-[A-Za-z0-9]{8}\.(js|css)$", RegexOptions.CultureInvariant, 1000)]
    private static partial Regex HashedAsset();
}
