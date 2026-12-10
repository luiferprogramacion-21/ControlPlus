using System.Reflection;

namespace ControlPlus.Api;

internal static class ReleaseVersion
{
    internal static string Display { get; } = typeof(ReleaseVersion).Assembly
        .GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion;
}
