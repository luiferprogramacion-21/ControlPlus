using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Threading;
using System.Windows.Forms;

// Compilado con .NET Framework de Windows. El paquete ZIP es un recurso del ejecutable.
internal static class SetupLauncher
{
    [STAThread]
    private static int Main(string[] args)
    {
        bool verify = args.Length == 1 && args[0] == "--verify";
        bool preview = args.Length == 1 && args[0] == "--preview";
        if (args.Length != 0 && !verify && !preview) return 2;
        try
        {
            var assembly = Assembly.GetExecutingAssembly();
            if (!verify && !preview && !new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))
            {
                using (var elevated = Process.Start(new ProcessStartInfo(assembly.Location) { UseShellExecute = true, Verb = "runas" }))
                {
                    elevated.WaitForExit();
                    return elevated.ExitCode;
                }
            }
            using (var zip = assembly.GetManifestResourceStream("ControlPlus.zip"))
            using (var hash = SHA256.Create())
            {
                var actual = BitConverter.ToString(hash.ComputeHash(zip)).Replace("-", "");
                if (!actual.Equals(SetupBuild.ZipHash, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("El ejecutable está incompleto. Copia de nuevo el archivo de la entrega.");
                if (verify) return 0;
                zip.Position = 0;
                if (preview) return RunInstaller(zip, true);
                using (var mutex = new Mutex(false, @"Global\ControlPlus.Setup"))
                {
                    try
                    {
                        if (!mutex.WaitOne(0)) throw new InvalidOperationException("Ya hay otro instalador de ControlPlus abierto.");
                    }
                    catch (AbandonedMutexException) { }
                    try { return RunInstaller(zip, false); }
                    finally { mutex.ReleaseMutex(); }
                }
            }
        }
        catch (Exception error)
        {
            if (!verify && !preview) MessageBox.Show(error.Message, "Instalación de ControlPlus", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static int RunInstaller(Stream zip, bool preview)
    {
        var root = Path.Combine(preview ? Path.GetTempPath() : Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            "ControlPlus-Setup-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            using (var archive = new ZipArchive(zip, ZipArchiveMode.Read, true))
            {
                foreach (var entry in archive.Entries)
                {
                    var file = Path.GetFullPath(Path.Combine(root, entry.FullName));
                    if (!file.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("El paquete contiene una ruta inválida.");
                    Directory.CreateDirectory(Path.GetDirectoryName(file));
                    entry.ExtractToFile(file);
                }
            }
            var shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var flags = preview ? " -FromSetup -PreviewOutputDirectory \"" + Path.Combine(root, "preview") + "\"" : " -FromSetup";
            var start = new ProcessStartInfo(shell, "-NoProfile -ExecutionPolicy Bypass -STA -File \"" +
                Path.Combine(root, "Show-ControlPlusInstaller.ps1") + "\"" + flags)
            { WorkingDirectory = root, UseShellExecute = false, CreateNoWindow = true };
            using (var process = Process.Start(start))
            {
                process.WaitForExit();
                if (preview && !File.Exists(Path.Combine(root, "preview", "instalacion-4.png"))) return 1;
                return process.ExitCode;
            }
        }
        finally { Directory.Delete(root, true); }
    }
}
