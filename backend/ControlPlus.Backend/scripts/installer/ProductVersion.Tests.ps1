#requires -Version 5.1
# Pruebas de metadatos y manifiestos con archivos ficticios: no compilan ni instalan, sin PostgreSQL ni servicios.
. (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')

Describe 'Versión semántica del producto' {
    foreach ($version in @('1.0.0', '0.0.0', '10.20.30', '01.04.02')) {
        It ('Acepta ' + $version) { (Test-ControlPlusProductVersion $version) | Should Be $true }
    }
    foreach ($version in @($null, '', '1', 'v1.0.0', '01.0.0', '1.02.3', '1.0.01', '1.0.0-01', '1.0.0-rc..1', '1.0.0+', '1.2.3-rc.1+win64', '1.2.3-0', "1.0.0`n")) {
        It ('Rechaza formato no válido: [' + $version + ']') { (Test-ControlPlusProductVersion $version) | Should Be $false }
    }
}

Describe 'Fuente única y coherencia del lockfile en PowerShell 5.1' {
    BeforeEach {
        $script:metadataPath = Join-Path $TestDrive 'frontend'
        New-Item -ItemType Directory -Path $script:metadataPath -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package.json'), '{"version":"1.0.0"}')
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package-lock.json'), '{"version":"1.0.0","packages":{"":{"version":"1.0.0"}}}')
    }
    It 'Lee la versión única incluyendo packages con clave raíz vacía' {
        (Get-ControlPlusPackageProductVersion $script:metadataPath) | Should Be '01.00.00'
    }
    It 'Rechaza el lockfile con otra versión global' {
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package-lock.json'), '{"version":"2.0.0","packages":{"":{"version":"1.0.0"}}}')
        { Get-ControlPlusPackageProductVersion $script:metadataPath } | Should Throw
    }
    It 'Rechaza el paquete raíz del lockfile con otra versión' {
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package-lock.json'), '{"version":"1.0.0","packages":{"":{"version":"2.0.0"}}}')
        { Get-ControlPlusPackageProductVersion $script:metadataPath } | Should Throw
    }
    It 'Rechaza un lockfile que no identifica el paquete raíz' {
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package-lock.json'), '{"version":"1.0.0","packages":{}}')
        { Get-ControlPlusPackageProductVersion $script:metadataPath } | Should Throw
    }
    It 'Rechaza versión numérica o no semántica en la fuente' {
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package.json'), '{"version":1}')
        { Get-ControlPlusPackageProductVersion $script:metadataPath } | Should Throw
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package.json'), '{"version":"v1.0.0"}')
        { Get-ControlPlusPackageProductVersion $script:metadataPath } | Should Throw
    }
    It 'Rechaza JSON incompleto sin iniciar herramientas de compilación' {
        [IO.File]::WriteAllText((Join-Path $script:metadataPath 'package-lock.json'), '{')
        { Get-ControlPlusPackageProductVersion $script:metadataPath } | Should Throw
    }
}

Describe 'Identificación verificable del paquete de ControlPlus' {
    BeforeEach {
        $script:fixturePath = Join-Path $TestDrive 'package'
        New-Item -ItemType Directory -Path (Join-Path $script:fixturePath 'api') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:fixturePath 'dependencies') -Force | Out-Null
        $files = @('api/ControlPlus.Api.exe', 'Install-ControlPlus.Core.ps1', 'Install-ControlPlus.Worker.ps1',
            'Install-ControlPlus.PublishedService.ps1', 'Install-ControlPlus.PostgreSql.ps1', 'Set-ControlPlusBrowser.ps1',
            'dependencies/postgresql-18.7-2-windows-x64.exe', 'VERSION.txt')
        $script:fixtureManifest = @{
            schemaVersion = 1; productVersion = '1.0.0'; sourceCommit = ('a' * 40); runtimeIdentifier = 'win-x64'
            expectedMigrations = @('20261124020000_ClosedShiftPaymentCorrectionV1')
            lastMigration = '20261124020000_ClosedShiftPaymentCorrectionV1'; files = @()
        }
        foreach ($relative in $files) {
            $path = Join-Path $script:fixturePath $relative.Replace('/', '\')
            $content = 'Archivo ficticio: nunca se ejecuta.'
            if ($relative -eq 'VERSION.txt') { $content = "ControlPlus 1.0.0`r`nCommit: " + ('a' * 40) + "`r`n" }
            [IO.File]::WriteAllText($path, $content)
            $script:fixtureManifest.files += @{ path = $relative; sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
        }
        $script:fixtureManifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $script:fixturePath 'manifest.json') -Encoding UTF8
    }
    It 'Valida versión del producto, commit, archivos y VERSION.txt coherentes' {
        (Read-ControlPlusInstallerManifest $script:fixturePath).productVersion | Should Be '1.0.0'
    }
    It 'Rechaza manifiestos antiguos sin versión del producto' {
        $script:fixtureManifest.Remove('productVersion')
        $script:fixtureManifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $script:fixturePath 'manifest.json') -Encoding UTF8
        { Read-ControlPlusInstallerManifest $script:fixturePath } | Should Throw
    }
    It 'Rechaza un producto con otra versión que VERSION.txt aunque los hashes coincidan' {
        $script:fixtureManifest.productVersion = '2.0.0'
        $script:fixtureManifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $script:fixturePath 'manifest.json') -Encoding UTF8
        { Read-ControlPlusInstallerManifest $script:fixturePath } | Should Throw
    }
    It 'Exige VERSION.txt dentro del inventario con hash' {
        $script:fixtureManifest.files = @($script:fixtureManifest.files | Where-Object { $_.path -ne 'VERSION.txt' })
        $script:fixtureManifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $script:fixturePath 'manifest.json') -Encoding UTF8
        { Read-ControlPlusInstallerManifest $script:fixturePath } | Should Throw
    }
    It 'Conserva el rechazo de archivos alterados' {
        [IO.File]::WriteAllText((Join-Path $script:fixturePath 'api\ControlPlus.Api.exe'), 'Alterado')
        { Read-ControlPlusInstallerManifest $script:fixturePath } | Should Throw
    }
}
