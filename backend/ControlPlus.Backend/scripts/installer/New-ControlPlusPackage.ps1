#requires -Version 5.1
<#
.SYNOPSIS
    Construye un ZIP autocontenido de instalación nueva para Windows x64.
.DESCRIPTION
    Se ejecuta en el equipo de desarrollo, sobre una copia Git limpia. Compila Angular y publica la API con
    su runtime .NET. No lee User Secrets, no abre ninguna base ni instala servicios. El equipo destino solo
    necesita Windows x64, Edge y el ZIP; PostgreSQL 18 va incluido. No necesita Git, Node ni el SDK de .NET.
#>
[CmdletBinding()]
param([string]$OutputDirectory = (Join-Path $env:TEMP 'ControlPlus-InstallerPackages'),
    [string]$DependencyCacheDirectory = (Join-Path $env:TEMP 'ControlPlus-PostgreSQL-Dependency-18.7-2'),
    [string]$DocumentsDirectory = '')

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$frontend = Join-Path $repo 'frontend'
$project = Join-Path $repo 'ControlPlus.Api\ControlPlus.Api.csproj'
$stage = $null
$temporaryBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')

function Invoke-ControlPlusPackageCommand {
    param([Parameter(Mandatory = $true)][string]$Executable, [string[]]$Arguments)
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw 'Una herramienta no pudo completar la compilación del paquete.' }
}

function Assert-ControlPlusPackageCleanTree {
    $changes = @(& git -C $repo status --porcelain)
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo comprobar el estado de Git.' }
    if ($changes.Count -ne 0) {
        throw 'El paquete de entrega requiere una copia Git limpia. No se incluirá trabajo pendiente ni archivos ajenos.'
    }
}

try {
    Assert-ControlPlusPackageCleanTree
    $commit = (& git -C $repo rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0 -or $commit -notmatch '^[a-fA-F0-9]{40}$') { throw 'No se pudo fijar la identificación técnica del paquete.' }
    . (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')
    $productVersion = Get-ControlPlusPackageProductVersion $frontend
    if ([string]::IsNullOrWhiteSpace($DocumentsDirectory)) { throw 'Indique la carpeta de documentos finales para incluirlos en el mismo ZIP.' }
    $documentsSource = Assert-ControlPlusInstallerPlainPath $DocumentsDirectory
    $documentNames = @('Ficha_Tecnica_ControlPlus.docx','Ficha_Tecnica_ControlPlus.pdf',
        'Manual_de_uso_ControlPlus_con_capturas.docx','Manual_de_uso_ControlPlus_con_capturas.pdf',
        'Guia_Instalacion_ControlPlus_Paso_a_Paso.docx','Guia_Instalacion_ControlPlus_Paso_a_Paso.pdf',
        'Guia_Respaldos_y_Recuperacion_ControlPlus.docx','Guia_Respaldos_y_Recuperacion_ControlPlus.pdf')
    $documentHashes = @{}
    foreach ($name in $documentNames) {
        $document = Assert-ControlPlusInstallerPlainPath (Join-Path $documentsSource $name)
        if (-not (Test-Path -LiteralPath $document -PathType Leaf)) { throw ('Falta un documento final: ' + $name) }
        $documentHashes[$name] = (Get-FileHash -LiteralPath $document -Algorithm SHA256).Hash
    }
    [xml]$projectMetadata = Get-Content -LiteralPath $project -Raw -Encoding UTF8
    $runtimePackage = @($projectMetadata.Project.ItemGroup.PackageReference |
        Where-Object { $_.Include -eq 'Microsoft.AspNetCore.Authentication.JwtBearer' })
    if ($runtimePackage.Count -ne 1 -or [string]$runtimePackage[0].Version -notmatch '^10\.0\.\d+$') {
        throw 'No se pudo fijar la revisión del runtime .NET 10 que requiere la API.'
    }
    $runtimeVersion = [string]$runtimePackage[0].Version
    foreach ($name in @('Instalar.cmd', 'Show-ControlPlusInstaller.ps1', 'Install-ControlPlus.Core.ps1',
        'Install-ControlPlus.Worker.ps1', 'Install-ControlPlus.PublishedService.ps1', 'Install-ControlPlus.PostgreSql.ps1',
        'Set-ControlPlusBrowser.ps1', 'PostgreSql.Dependency.json', 'README-package.txt')) {
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) {
            throw "Falta un archivo del instalador: $name."
        }
    }
    $salesTests = Get-Content -LiteralPath (Join-Path $repo 'ControlPlus.Api.Tests\SalesApiFlowTests.cs') -Raw -Encoding UTF8
    $catalog = [regex]::Match($salesTests, '(?s)string\[\]\s+ExpectedAppliedMigrations\s*=\s*\[(?<items>.*?)\]')
    if (-not $catalog.Success) { throw 'No se encontró el catálogo esperado de migraciones.' }
    $migrations = @([regex]::Matches($catalog.Groups['items'].Value, '"(?<id>\d{14}_[A-Za-z0-9_]+)"') |
        ForEach-Object { $_.Groups['id'].Value })
    if ($migrations.Count -eq 0 -or @($migrations | Select-Object -Unique).Count -ne $migrations.Count -or
        (($migrations | Sort-Object) -join '|') -cne ($migrations -join '|')) {
        throw 'El catálogo esperado de migraciones está vacío, repetido o desordenado.'
    }
    $stage = Join-Path $temporaryBase ('controlplus-installer-package-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage | Out-Null
    $packageRoot = Join-Path $stage 'package'
    $api = Join-Path $packageRoot 'api'
    New-Item -ItemType Directory -Path $packageRoot | Out-Null
    $dependency = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'PostgreSql.Dependency.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    . (Join-Path $PSScriptRoot 'Install-ControlPlus.PostgreSql.ps1')
    New-Item -ItemType Directory -Path $DependencyCacheDirectory -Force | Out-Null
    $cachedInstaller = Join-Path $DependencyCacheDirectory $dependency.fileName
    if (-not (Test-Path -LiteralPath $cachedInstaller -PathType Leaf)) {
        Invoke-WebRequest -Uri $dependency.url -UseBasicParsing -OutFile $cachedInstaller
    }
    $dependencyDirectory = Join-Path $packageRoot 'dependencies'
    New-Item -ItemType Directory -Path $dependencyDirectory | Out-Null
    Copy-Item -LiteralPath $cachedInstaller -Destination (Join-Path $dependencyDirectory $dependency.fileName)
    $null = Assert-ControlPlusPostgreSqlPayload $packageRoot $dependency

    Push-Location $frontend
    try {
        Invoke-ControlPlusPackageCommand -Executable 'npm.cmd' -Arguments @('ci', '--no-audit', '--no-fund')
        Invoke-ControlPlusPackageCommand -Executable 'npm.cmd' -Arguments @('run', 'build')
    }
    finally { Pop-Location }
    Invoke-ControlPlusPackageCommand -Executable 'dotnet' -Arguments @('publish', $project,
        '-c', 'Release', '-r', 'win-x64', '--self-contained', 'true', '-o', $api,
        '-m:1', '/p:BuildInParallel=false', ('/p:RuntimeFrameworkVersion=' + $runtimeVersion),
        '/warnaserror', '--nologo')
    $runtimeConfiguration = Get-Content -LiteralPath (Join-Path $api 'ControlPlus.Api.runtimeconfig.json') -Raw -Encoding UTF8 |
        ConvertFrom-Json
    $includedFrameworks = @($runtimeConfiguration.runtimeOptions.includedFrameworks)
    if ($includedFrameworks.Count -lt 2 -or
        @($includedFrameworks | Where-Object { $_.version -cne $runtimeVersion }).Count -gt 0) {
        throw 'La publicación no contiene los runtimes .NET y ASP.NET Core de la revisión requerida.'
    }
    $webBuild = Join-Path $frontend 'dist\controlplus-frontend\browser'
    if (-not (Test-Path -LiteralPath (Join-Path $webBuild 'index.html') -PathType Leaf)) {
        throw 'La compilación de la pantalla no produjo index.html.'
    }
    $webRoot = Join-Path $api 'wwwroot'
    New-Item -ItemType Directory -Path $webRoot -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $webBuild -Force) {
        Copy-Item -LiteralPath $item.FullName -Destination $webRoot -Recurse
    }
    foreach ($name in @('Instalar.cmd', 'Show-ControlPlusInstaller.ps1', 'Install-ControlPlus.Core.ps1',
        'Install-ControlPlus.Worker.ps1', 'Install-ControlPlus.PublishedService.ps1',
        'Install-ControlPlus.PostgreSql.ps1', 'Set-ControlPlusBrowser.ps1','SetupMaintenance.ps1')) {
        $sourceFile = Join-Path $PSScriptRoot $name
        $destinationFile = Join-Path $packageRoot $name
        if ([IO.Path]::GetExtension($name) -eq '.ps1') {
            # Windows PowerShell 5.1 necesita BOM para interpretar los mensajes UTF-8 en español.
            [IO.File]::WriteAllText($destinationFile, [IO.File]::ReadAllText($sourceFile, [Text.Encoding]::UTF8),
                (New-Object Text.UTF8Encoding($true)))
        }
        else { Copy-Item -LiteralPath $sourceFile -Destination $destinationFile }
    }
    foreach ($scriptPath in @('installer\Uninstall-ControlPlus.ps1','service\Uninstall-ControlPlusService.ps1')) {
        $sourceFile=Join-Path (Split-Path -Parent $PSScriptRoot) $scriptPath
        [IO.File]::WriteAllText((Join-Path $api (Split-Path -Leaf $scriptPath)),[IO.File]::ReadAllText($sourceFile),[Text.UTF8Encoding]::new($true))
    }
    $readme = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'README-package.txt'), [Text.Encoding]::UTF8)
    $readme = $readme.Replace('{{PRODUCT_VERSION}}', $productVersion).Replace('{{SOURCE_COMMIT}}', $commit.ToLowerInvariant())
    [IO.File]::WriteAllText((Join-Path $packageRoot 'LEEME.txt'), $readme, (New-Object Text.UTF8Encoding($true)))
    [IO.File]::WriteAllText((Join-Path $packageRoot 'VERSION.txt'),
        ("ControlPlus $productVersion`r`nCommit: " + $commit.ToLowerInvariant() + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    foreach ($name in @('controlplus-logo.png', 'controlplus.ico')) {
        Copy-Item -LiteralPath (Join-Path $frontend ('public\' + $name)) -Destination (Join-Path $packageRoot $name)
    }
    foreach ($name in @('ControlPlus.Api.exe', 'ControlPlus.Api.dll', 'coreclr.dll', 'hostfxr.dll', 'wwwroot\index.html')) {
        if (-not (Test-Path -LiteralPath (Join-Path $api $name) -PathType Leaf)) {
            throw 'La publicación no produjo la aplicación autocontenida completa.'
        }
    }
    $recoverySource = Join-Path $api 'recovery'
    foreach ($name in @('Recuperar.cmd','Show-ControlPlusRecovery.ps1','Recovery.Worker.ps1','Recovery.Core.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $recoverySource $name) -PathType Leaf)) { throw 'La publicación no contiene la herramienta de recuperación completa.' }
    }
    Copy-Item -LiteralPath $recoverySource -Destination (Join-Path $packageRoot 'recovery') -Recurse
    $recoveryLauncher = "@echo off`r`nsetlocal`r`ncall `"%~dp0recovery\Recuperar.cmd`"`r`n"
    [IO.File]::WriteAllText((Join-Path $packageRoot 'Recuperar.cmd'), $recoveryLauncher, [Text.Encoding]::ASCII)
    $documentsTarget = Join-Path $packageRoot 'Documentos'
    New-Item -ItemType Directory -Path $documentsTarget | Out-Null
    foreach ($name in $documentNames) {
        $source = Join-Path $documentsSource $name
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -cne $documentHashes[$name]) { throw 'Un documento cambió durante el empaquetado.' }
        Copy-Item -LiteralPath $source -Destination (Join-Path $documentsTarget $name)
    }
    Copy-Item -LiteralPath (Join-Path $repo 'docs\manual-de-uso.md') -Destination (Join-Path $documentsTarget 'Manual_de_uso.md')
    Copy-Item -LiteralPath (Join-Path $repo 'CAMBIOS.md') -Destination (Join-Path $documentsTarget 'Cambios_de_la_version.md')
    # Solo se empaquetan archivos de la publicación y las rutas explícitas anteriores.
    # Nunca se transporta la configuración privada ni una copia de la base del equipo desarrollador.
    $files = @(Get-ChildItem -LiteralPath $packageRoot -File -Recurse -Force | Sort-Object FullName)
    foreach ($file in $files) {
        if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            $file.Name -match '(?i)^api-secrets|^secrets\.json$|\.dump(?:\.cpbk)?$|^\.env') {
            throw 'La publicación contiene un archivo privado o un enlace no admitido.'
        }
        if ($file.Name -like 'appsettings*.json') {
            $configurationText = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
            if ($configurationText -match '(?i)"(?:SigningKey|MasterKey|Password|EncryptionPassphrase)"\s*:') {
                throw 'La configuración pública contiene una propiedad reservada para secretos.'
            }
        }
    }
    $hashes = @($files | ForEach-Object {
        [ordered]@{
            path = $_.FullName.Substring($packageRoot.Length + 1).Replace('\', '/')
            sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    })
    $manifest = [ordered]@{
        schemaVersion = 1
        productVersion = $productVersion
        sourceCommit = $commit.ToLowerInvariant()
        runtimeIdentifier = 'win-x64'
        runtimeVersion = $runtimeVersion
        postgreSql = $dependency
        lastMigration = $migrations[-1]
        expectedMigrations = $migrations
        files = $hashes
    }
    [IO.File]::WriteAllText((Join-Path $packageRoot 'manifest.json'),
        ($manifest | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
    Assert-ControlPlusPackageCleanTree
    if ((& git -C $repo rev-parse HEAD).Trim() -cne $commit) { throw 'El commit cambió durante la publicación.' }
    if ((Get-ControlPlusPackageProductVersion $frontend) -cne $productVersion) { throw 'La versión del producto cambió durante la publicación.' }
    $output = [IO.Path]::GetFullPath($OutputDirectory)
    # El ZIP se genera fuera de la copia de trabajo para que no se convierta en un archivo propio sin seguimiento.
    $gitRoot = [IO.Path]::GetFullPath((& git -C $repo rev-parse --show-toplevel).Trim()).TrimEnd('\', '/')
    if ($output.StartsWith($gitRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals($output, $gitRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Elija una carpeta de salida fuera del repositorio.'
    }
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    $zipName = 'ControlPlus-Instalador-' + $productVersion + '-win-x64-' + $commit.Substring(0, 7).ToLowerInvariant() + '.zip'
    $zipPath = Join-Path $output $zipName
    $hashPath = $zipPath + '.sha256'
    if ((Test-Path -LiteralPath $zipPath) -or (Test-Path -LiteralPath $hashPath)) {
        throw 'Ya existe un paquete con esa versión en la carpeta de salida. No se reemplazará.'
    }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archivePath = Join-Path $stage $zipName
    $zipStream = [IO.File]::Open($archivePath, [IO.FileMode]::CreateNew)
    $archive = New-Object IO.Compression.ZipArchive($zipStream, [IO.Compression.ZipArchiveMode]::Create, $false)
    try {
        foreach ($file in Get-ChildItem -LiteralPath $packageRoot -File -Recurse -Force | Sort-Object FullName) {
            $relative = $file.FullName.Substring($packageRoot.Length + 1).Replace('\', '/')
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $relative,
                [IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    }
    finally { $archive.Dispose(); $zipStream.Dispose() }
    $zipHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::Copy($archivePath, $zipPath, $false)
    [IO.File]::WriteAllText($hashPath, "$zipHash  $zipName`r`n", (New-Object Text.UTF8Encoding($false)))
    Write-Output 'CONTROLPLUS_INSTALLER_PACKAGE_OK'
    Write-Output ('PRODUCT_VERSION=' + $productVersion)
    Write-Output $zipPath
    Write-Output ('SHA256=' + $zipHash)
}
finally {
    if ($stage -and (Test-Path -LiteralPath $stage)) {
        $resolvedStage = [IO.Path]::GetFullPath($stage)
        $stageParent = [IO.Path]::GetFullPath((Split-Path -Parent $resolvedStage)).TrimEnd('\', '/')
        $stageName = Split-Path -Leaf $resolvedStage
        if ([string]::Equals($stageParent, $temporaryBase, [StringComparison]::OrdinalIgnoreCase) -and
            $stageName -cmatch '^controlplus-installer-package-[0-9a-f]{32}$') {
            Remove-Item -LiteralPath $resolvedStage -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
