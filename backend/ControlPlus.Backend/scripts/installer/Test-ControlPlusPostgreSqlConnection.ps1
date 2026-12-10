#requires -Version 5.1
<#
.SYNOPSIS
    Comprueba claves existentes sobre un PostgreSQL SCRAM completamente temporal.
.DESCRIPTION
    No consulta el puerto 5432 ni el 5000, no registra servicios y no usa datos del negocio.
    Las claves ficticias solo viajan en memoria, stdin o un pwfile temporal retirado tras initdb.
#>
[CmdletBinding()]
param([string]$PgBinDirectory = 'C:\Program Files\PostgreSQL\18\bin')

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')
$testRoot = Join-Path $env:TEMP ('ControlPlus-PgConnectionTest-' + [guid]::NewGuid().ToString('N'))
$dataDirectory = Join-Path $testRoot 'pgdata'
$started = $false; $completed = $false; $cleaned = $false; $checks = 0
$currentPassword = 'x' # Clave ficticia corta: el flujo existente no puede imponer doce caracteres.
$passwordFile = Join-Path $testRoot 'password.tmp'
$port = 0
$stage = 'initdb'

function Assert-ConnectionTest([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:checks++
}
function Assert-OwnCluster {
    $root = [IO.Path]::GetFullPath($script:testRoot).TrimEnd('\') + '\'
    $data = [IO.Path]::GetFullPath($script:dataDirectory)
    if (-not $data.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -or $script:port -in @(5432,5000) -or $script:port -lt 1024) {
        throw 'El escenario de conexión no está aislado del equipo operativo.'
    }
}
function Invoke-OwnPgCtl([string[]]$Arguments) {
    Assert-OwnCluster
    $out = Join-Path $script:testRoot ('pgctl-' + [guid]::NewGuid().ToString('N') + '.out')
    $controlErrorPath = $out + '.err'
    $process = $null
    try {
        $quoted = ($Arguments | ForEach-Object { ConvertTo-ControlPlusInstallerArgument $_ }) -join ' '
        $process = Start-Process -FilePath (Join-Path $script:PgBinDirectory 'pg_ctl.exe') -ArgumentList $quoted `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError $controlErrorPath
        $null = $process.Handle
        if (-not $process.WaitForExit(120000)) { $process.Kill(); throw 'El control del PostgreSQL temporal superó el tiempo permitido.' }
        if ($process.ExitCode -ne 0) { throw 'Falló el control del PostgreSQL temporal.' }
    }
    finally { if ($process) { $process.Dispose() } }
}
function Invoke-OwnSql([string]$Sql) {
    Assert-OwnCluster
    $context = @{ PgBinDirectory=$script:PgBinDirectory; PgPort=$script:port }
    return Invoke-ControlPlusInstallerSql $context 'postgres' $Sql $script:currentPassword 'Falló una consulta del escenario temporal.'
}
function Get-OwnFingerprint {
    # Solo salen huellas; las claves y los hashes de autenticación no se imprimen.
    return Invoke-OwnSql @'
SELECT md5(string_agg(datname || ':' || datdba::text, '|' ORDER BY datname)) FROM pg_database;
SELECT md5(string_agg(rolname || ':' || rolsuper::text || ':' || coalesce(rolpassword,''), '|' ORDER BY rolname)) FROM pg_authid;
'@
}
function Assert-Rejected([string]$Password,[hashtable]$Context) {
    $rejected = $false
    try { $null = Test-ControlPlusPostgreSqlConnection -Password $Password -TestContext $Context }
    catch {
        $rejected = $true
        Assert-ConnectionTest ($_.Exception.Message -ceq 'POSTGRES_CONNECTION_FAILED') 'El rechazo no devolvió el código fijo de acceso.'
    }
    Assert-ConnectionTest $rejected 'Se aceptó una contraseña que no pertenece al servidor.'
}

try {
    foreach ($name in @('psql.exe','initdb.exe','pg_ctl.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $PgBinDirectory $name) -PathType Leaf)) { throw 'Faltan herramientas PostgreSQL para la prueba temporal.' }
    }
    do {
        $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
        try { $listener.Start(); $port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port }
        finally { $listener.Stop() }
    } while ($port -in @(5432,5000))
    New-Item -ItemType Directory -Path $testRoot | Out-Null
    Assert-OwnCluster
    [IO.File]::WriteAllText($passwordFile, $currentPassword, [Text.UTF8Encoding]::new($false))
    $null = Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $PgBinDirectory 'initdb.exe') `
        -Arguments @('-D',$dataDirectory,'-U','postgres','--auth-local=scram-sha-256','--auth-host=scram-sha-256',
            '--pwfile',$passwordFile,'-E','UTF8','--no-locale') -FailureMessage 'No se pudo preparar PostgreSQL temporal con SCRAM.'
    Remove-Item -LiteralPath $passwordFile -Force
    $started = $true
    Invoke-OwnPgCtl @('-D',$dataDirectory,'-o',('-p ' + $port + ' -c listen_addresses=127.0.0.1'),
        '-l',(Join-Path $testRoot 'postgres.log'),'-w','start')
    $context = @{ PgBinDirectory=$PgBinDirectory; PgPort=$port; PgDataDirectory=$dataDirectory }
    $stage = 'initial-fingerprint'
    $before = Get-OwnFingerprint
    $result = Test-ControlPlusPostgreSqlConnection -Password $currentPassword -TestContext $context
    Assert-ConnectionTest ($result.Code -ceq 'POSTGRES_CONNECTION_OK' -and $result.ServerMajorVersion -eq 18) 'No se aceptó la contraseña existente corta.'
    Assert-Rejected 'FicticiaIncorrectaNuncaPublicada' $context
    Assert-ConnectionTest ((Get-OwnFingerprint) -ceq $before) 'La comprobación alteró bases o roles del escenario temporal.'
    $stage = 'password-change'
    $nextPassword = ' á! '
    $literal = $nextPassword.Replace("'","''")
    $null = Invoke-OwnSql ("ALTER ROLE postgres PASSWORD '" + $literal + "';")
    $currentPassword = $nextPassword
    $stage = 'symbols-fingerprint'
    $beforeSymbols = Get-OwnFingerprint
    $result = Test-ControlPlusPostgreSqlConnection -Password $currentPassword -TestContext $context
    Assert-ConnectionTest ($result.Code -ceq 'POSTGRES_CONNECTION_OK') 'No se conservaron espacios y caracteres de la contraseña existente.'
    Assert-Rejected ($currentPassword.Trim()) $context
    Assert-ConnectionTest ((Get-OwnFingerprint) -ceq $beforeSymbols) 'La comprobación con símbolos alteró bases o roles.'
    $completed = $true
}
catch { throw ('El escenario temporal falló en: ' + $stage + '. ' + $_.Exception.Message) }
finally {
    $currentPassword = $null; $nextPassword = $null; $literal = $null
    if ($started) {
        Assert-OwnCluster
        Invoke-OwnPgCtl @('-D',$dataDirectory,'-m','fast','-w','stop')
        $started = $false
    }
    if (Test-Path -LiteralPath $testRoot) {
        $resolved = [IO.Path]::GetFullPath($testRoot)
        $parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
        if (-not $started -and (Split-Path -Parent $resolved) -ieq $parent -and
            (Split-Path -Leaf $resolved) -cmatch '^ControlPlus-PgConnectionTest-[a-f0-9]{32}$') {
            Remove-Item -LiteralPath $resolved -Recurse -Force
            $cleaned = -not (Test-Path -LiteralPath $resolved)
        }
    }
}
if ($completed -and $cleaned) {
    Write-Output ('POSTGRES_CONNECTION_TESTS_OK checks=' + $checks)
    Write-Output 'SCRAM: clave corta, espacios y caracteres conservados; claves erróneas rechazadas; sin cambios de bases/roles y limpieza confirmada.'
}
else { throw 'El escenario temporal no terminó o no se pudo retirar.' }
