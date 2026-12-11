#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PackageZip)
$ErrorActionPreference='Stop'
$package=Get-Item -LiteralPath $PackageZip
if ($package.Name -cnotmatch '^ControlPlus-Instalador-([0-9]{2}\.[0-9]{2}\.[0-9]{2})-win-x64-[0-9a-f]{7}\.zip$') {throw 'Nombre de paquete inesperado.'}
$version=$Matches[1]
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($package.FullName)
try {
    foreach ($name in @('Show-ControlPlusInstaller.ps1','SetupMaintenance.ps1','api/Uninstall-ControlPlus.ps1','recovery/Show-ControlPlusRecovery.ps1','manifest.json')) {
        if (-not $archive.GetEntry($name)) {throw "Falta $name en el ZIP."}
    }
    $reader=New-Object IO.StreamReader($archive.GetEntry('manifest.json').Open())
    try {$manifest=$reader.ReadToEnd() | ConvertFrom-Json} finally {$reader.Dispose()}
    if ($manifest.productVersion -cne $version -or $manifest.sourceCommit -cne (& git -C $PSScriptRoot rev-parse HEAD)) {throw 'El ZIP debe corresponder a la versión y al commit de esta copia de compilación.'}
}
finally {$archive.Dispose()}
$target=Join-Path $package.DirectoryName ("ControlPlus-Setup-$version.exe")
if (Test-Path -LiteralPath $target) {throw 'El ejecutable de esta versión ya existe.'}
$stage=Join-Path $env:TEMP ('cp-setup-build-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    $hash=(Get-FileHash -LiteralPath $package.FullName).Hash
    $info=Join-Path $stage 'SetupBuild.cs'
    $numeric=([version]$version).ToString(3)
    [IO.File]::WriteAllText($info, @"
using System.Reflection;
[assembly: AssemblyProduct("ControlPlus")]
[assembly: AssemblyTitle("Instalar ControlPlus")]
[assembly: AssemblyFileVersion("$numeric.0")]
[assembly: AssemblyInformationalVersion("$version")]
internal static class SetupBuild { internal const string ZipHash = "$hash"; }
"@)
    $compiler=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $exe=Join-Path $stage 'Setup.exe'
    $icon=Join-Path $PSScriptRoot '..\..\frontend\public\controlplus.ico'
    & $compiler /nologo /target:winexe /platform:x64 /optimize+ "/out:$exe" "/win32icon:$icon" "/resource:$($package.FullName),ControlPlus.zip" /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll /reference:System.Windows.Forms.dll $info (Join-Path $PSScriptRoot 'SetupLauncher.cs')
    if ($LASTEXITCODE -ne 0) {throw 'Falló la compilación del instalador.'}
    $check=Start-Process -FilePath $exe -ArgumentList '--verify' -WindowStyle Hidden -Wait -PassThru
    if ($check.ExitCode -ne 0) {throw 'Falló la verificación del ZIP dentro del ejecutable.'}
    [IO.File]::Copy($exe,$target,$false)
    $exeHash=(Get-FileHash -LiteralPath $target).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText($target+'.sha256',$exeHash+'  '+[IO.Path]::GetFileName($target)+"`r`n")
    Write-Output "CONTROLPLUS_SETUP_OK $target $exeHash"
}
finally {
    if ((Split-Path -Parent $stage) -eq $env:TEMP -and (Split-Path -Leaf $stage) -match '^cp-setup-build-[0-9a-f]{32}$') {Remove-Item -LiteralPath $stage -Force -Recurse}
}
