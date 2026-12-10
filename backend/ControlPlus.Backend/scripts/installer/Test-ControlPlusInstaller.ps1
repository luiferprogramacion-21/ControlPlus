#requires -Version 5.1
<#
.SYNOPSIS
    Prueba el instalador nuevo en PostgreSQL 18 y carpetas temporales aislados.

.DESCRIPTION
    Recibe un paquete ya construido. Analiza los scripts de PowerShell y verifica instalación vacía,
    acceso del Administrador, caja y ausencia de datos comerciales de muestra. Comprueba además que
    los rechazos por base o roles preexistentes conservan sus filas y credenciales.

    Cada escenario crea su propio clúster PostgreSQL en TEMP, escucha únicamente en 127.0.0.1 y usa
    un puerto distinto de 5432. Las bases se llaman controlplus_test_<id>; la API utiliza un puerto
    distinto de 5000. No instala ni detiene servicios de Windows, no utiliza ProgramData de la tienda
    y no abre la base real controlplus. El entorno propio se retira al terminar, incluso ante un error.

    La autenticación trust está limitada al clúster de prueba que acaba de crearse. Las contraseñas
    de aplicación se generan en memoria; no se imprimen ni se reciben como argumentos de procesos.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$PackageDirectory,
    [string]$PgBinDirectory = 'C:\Program Files\PostgreSQL\18\bin',
    [string]$ExpectedProductVersion = ''
)

$ErrorActionPreference = 'Stop'
$testId = [guid]::NewGuid().ToString('N')
$testRoot = Join-Path $env:TEMP ('ControlPlus-InstallerTest-' + $testId)
$testContexts = New-Object System.Collections.Generic.List[hashtable]
$testClusters = New-Object System.Collections.Generic.List[hashtable]
$checks = 0
$completed = $false
$package = $null

function Assert-InstallerTest([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw ('Prueba del instalador: ' + $Message) }
    $script:checks++
}

function New-TestSecret([int]$Bytes = 24) {
    $buffer = New-Object byte[] $Bytes
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buffer) }
    finally { $rng.Dispose() }
    return -join ($buffer | ForEach-Object { $_.ToString('x2') })
}

function New-TestPin {
    $buffer = New-Object byte[] 4
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buffer) }
    finally { $rng.Dispose() }
    return (([BitConverter]::ToUInt32($buffer, 0) % 9000) + 1000).ToString()
}

function Get-IsolatedPort([int[]]$ExcludedPorts = @()) {
    do {
        $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
        try { $listener.Start(); $port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port }
        finally { $listener.Stop() }
    } while ($port -in (@(5000, 5432) + $ExcludedPorts))
    return $port
}

function Get-QuotedTestArguments([string[]]$Values) {
    # Los argumentos de estas pruebas son rutas Windows o valores generados localmente. El SQL nunca
    # pasa por aquí: se escribe por stdin. Las comillas no son válidas dentro de una ruta Windows.
    return ($Values | ForEach-Object {
        if ($_ -match '"') { throw 'Un argumento de prueba tiene comillas inesperadas.' }
        '"' + $_.TrimEnd('\') + '"'
    }) -join ' '
}

function Invoke-IsolatedProcess([string]$Executable, [string[]]$Arguments, [string]$InputText = '') {
    if ([IO.Path]::GetFileName($Executable) -ieq 'pg_ctl.exe') {
        # pg_ctl puede terminar y dejar las tuberías heredadas abiertas en postgres.exe. Sus salidas
        # van a archivos propios en lugar de ReadToEndAsync, como requiere un servidor persistente.
        $outputPath = Join-Path $script:testRoot ('pgctl-' + [guid]::NewGuid().ToString('N') + '.out')
        $errorPath = $outputPath + '.err'
        $process = $null
        try {
            $process = Start-Process -FilePath $Executable -ArgumentList (Get-QuotedTestArguments $Arguments) `
                -WindowStyle Hidden -PassThru -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath
            $null = $process.Handle
            if (-not $process.WaitForExit(120000)) { $process.Kill(); throw 'pg_ctl superó el tiempo de espera.' }
            # El servidor puede conservar abiertos esos archivos hasta pg_ctl stop. No se leen ni
            # se eliminan aquí; la limpieza final los retira después de detener el clúster propio.
            return @{ ExitCode = $process.ExitCode; Output = ''; Error = '' }
        }
        finally {
            if ($null -ne $process) { $process.Dispose() }
        }
    }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $Executable
    $info.Arguments = Get-QuotedTestArguments $Arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    $info.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
    # No se heredan credenciales PostgreSQL o selección de servidor del equipo del desarrollador.
    foreach ($name in @('PGPASSWORD', 'PGPASSFILE', 'PGSERVICE', 'PGSERVICEFILE', 'PGHOST', 'PGPORT', 'PGDATABASE', 'PGUSER')) {
        $info.EnvironmentVariables.Remove($name)
    }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try {
        if (-not $process.Start()) { throw 'No se pudo iniciar una herramienta de prueba.' }
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if ($InputText) { $process.StandardInput.Write($InputText) }
        $process.StandardInput.Close()
        if (-not $process.WaitForExit(120000)) {
            $process.Kill()
            $process.WaitForExit()
            throw 'Una herramienta aislada superó el tiempo de espera.'
        }
        # stderr se conserva solo en memoria: una respuesta de PostgreSQL puede contener el SQL.
        return @{ ExitCode = $process.ExitCode; Output = $stdout.Result; Error = $stderr.Result }
    }
    finally { $process.Dispose() }
}

function Assert-TestCluster([hashtable]$Cluster) {
    Assert-InstallerTest ($Cluster.Port -ne 5432 -and $Cluster.Port -ne 5000) 'Un puerto coincide con la tienda.'
    $root = [IO.Path]::GetFullPath($script:testRoot).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $data = [IO.Path]::GetFullPath($Cluster.DataDirectory)
    Assert-InstallerTest ($data.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) 'El clúster no está bajo su carpeta temporal.'
}

function New-IsolatedCluster([string]$Name) {
    $clusterRoot = Join-Path $script:testRoot $Name
    New-Item -ItemType Directory -Path $clusterRoot -Force | Out-Null
    $cluster = @{
        Name = $Name; Root = $clusterRoot; DataDirectory = (Join-Path $clusterRoot 'pgdata')
        Port = (Get-IsolatedPort); Started = $false
    }
    Assert-TestCluster $cluster
    $script:testClusters.Add($cluster)
    $initialized = Invoke-IsolatedProcess (Join-Path $script:PgBinDirectory 'initdb.exe') @(
        '-D', $cluster.DataDirectory, '-U', 'postgres', '-A', 'trust', '-E', 'UTF8', '--no-locale')
    if ($initialized.ExitCode -ne 0) { throw 'No se pudo preparar el clúster PostgreSQL temporal.' }
    # Marcar antes de iniciar permite intentar detener un servidor que haya arrancado aunque falle
    # después la comprobación del proceso de control. Nunca se limpia un servidor vivo a ciegas.
    $cluster.Started = $true
    $started = Invoke-IsolatedProcess (Join-Path $script:PgBinDirectory 'pg_ctl.exe') @(
        '-D', $cluster.DataDirectory, '-o', ('-p ' + $cluster.Port + ' -c listen_addresses=127.0.0.1'),
        '-l', (Join-Path $clusterRoot 'postgres.log'), '-w', 'start')
    if ($started.ExitCode -ne 0) { throw 'No se pudo iniciar el clúster PostgreSQL temporal.' }
    $cluster.Started = $true
    return $cluster
}

function Invoke-TestSql([hashtable]$Cluster, [string]$Database, [string]$Sql) {
    Assert-TestCluster $Cluster
    if ($Database -ne 'postgres' -and $Database -notmatch '^controlplus_test_[0-9a-f]{32}$') {
        throw 'El nombre de la base no es exclusivo de pruebas.'
    }
    $result = Invoke-IsolatedProcess (Join-Path $script:PgBinDirectory 'psql.exe') @(
        '-X', '-w', '-h', '127.0.0.1', '-p', [string]$Cluster.Port, '-U', 'postgres',
        '-d', $Database, '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=sqlstate', '-A', '-t', '-q', '-F', '|', '-f', '-') ($Sql + "`n")
    if ($result.ExitCode -ne 0) {
        $state = [regex]::Match([string]$result.Error, '(?m)(?:ERROR|FATAL):\s+([0-9A-Z]{5})\b').Groups[1].Value
        if (-not $state) { $state = 'no disponible' }
        throw ('Falló una consulta temporal de pruebas en la línea ' + $MyInvocation.ScriptLineNumber + '. SQLSTATE: ' + $state + '.')
    }
    return @($result.Output -split '\r?\n' | Where-Object { $_ -ne '' })
}

function New-TestContext([hashtable]$Cluster, [string]$DirectoryName, [string]$DatabaseName = '') {
    if (-not $DatabaseName) { $DatabaseName = 'controlplus_test_' + [guid]::NewGuid().ToString('N') }
    $contextRoot = Join-Path $Cluster.Root $DirectoryName
    $context = @{
        DatabaseName = $DatabaseName; PgPort = $Cluster.Port; Port = $Cluster.Port
        PgBinDirectory = $script:PgBinDirectory
        InstallDirectory = (Join-Path $contextRoot 'api')
        DataDirectory = (Join-Path $contextRoot 'configuration')
        ApiPort = (Get-IsolatedPort @($Cluster.Port)); SkipWindowsService = $true
    }
    $script:testContexts.Add($context)
    return $context
}

function New-TestRequest {
    $pin = New-TestPin
    $backupPassphrase = New-TestSecret
    return @{
        EstablishmentName = 'Prueba aislada del instalador'; Identification = ''
        AdminUserName = 'administrador_prueba'; AdminDisplayName = 'Administrador de prueba'
        AdminPassword = $pin; AdminPasswordConfirmation = $pin
        PostgresPassword = (New-TestSecret)
        BackupPassphrase = $backupPassphrase; BackupPassphraseConfirmation = $backupPassphrase
        LocalBackupPath = ''; ExternalBackupPath = ''; ConfigureBackupsLater = $true
    }
}

function Assert-NoRequestSecrets([string]$Text, [hashtable]$Request) {
    foreach ($name in @('AdminPassword', 'PostgresPassword', 'BackupPassphrase')) {
        Assert-InstallerTest (-not $Text.Contains([string]$Request[$name])) ('Una respuesta reveló el secreto ' + $name + '.')
    }
}

function Assert-InstallationRejected([hashtable]$Request, [hashtable]$Context, [string]$Reason) {
    $rejected = $false
    $response = ''
    try {
        $unexpected = Invoke-ControlPlusInstallation -Request $Request -PackageDirectory $script:package -TestContext $Context
        $response = $unexpected | ConvertTo-Json -Depth 8 -Compress
    }
    catch {
        $rejected = $true
        $response = [string]$_.Exception.Message
    }
    Assert-NoRequestSecrets $response $Request
    Assert-InstallerTest $rejected $Reason
}

function Get-LogicalSnapshot([hashtable]$Cluster, [string]$Database) {
    # Se comparan todas las filas, no solo los conteos. El hash se calcula en PostgreSQL; ni los
    # datos de usuarios ni los hashes de contraseña salen de la base como texto de diagnóstico.
    $tables = @(Invoke-TestSql $Cluster $Database @'
SELECT quote_ident(n.nspname) || '.' || quote_ident(c.relname)
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind IN ('r', 'p')
  AND n.nspname IN ('public', 'auditoria', 'caja', 'catalogo', 'compras', 'configuracion', 'seguridad', 'ventas')
ORDER BY n.nspname, c.relname;
'@)
    $queries = foreach ($table in $tables) {
        $label = $table.Replace("'", "''")
        "SELECT '$label' || '|' || count(*)::text || '|' || md5(coalesce(string_agg(row_to_json(s)::text, '' ORDER BY row_to_json(s)::text), '')) FROM $table s;"
    }
    $rows = @(Invoke-TestSql $Cluster $Database ($queries -join "`n"))
    $structure = @(Invoke-TestSql $Cluster $Database @'
WITH scope AS (
    SELECT oid FROM pg_namespace
    WHERE nspname IN ('public', 'auditoria', 'caja', 'catalogo', 'compras', 'configuracion', 'seguridad', 'ventas')
), definitions AS (
    SELECT 'relation|' || n.nspname::text || '.' || c.relname::text || '|' || c.relkind::text AS definition
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE c.relnamespace IN (SELECT oid FROM scope)
    UNION ALL
    SELECT 'column|' || n.nspname::text || '.' || c.relname::text || '|' || a.attnum::text || '|' || a.attname::text || '|' ||
           format_type(a.atttypid, a.atttypmod) || '|' || a.attnotnull::text || '|' ||
           coalesce(pg_get_expr(d.adbin, d.adrelid), '')
    FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
    WHERE a.attnum > 0 AND NOT a.attisdropped AND c.relnamespace IN (SELECT oid FROM scope)
    UNION ALL
    SELECT 'constraint|' || conrelid::regclass::text || '|' || conname::text || '|' ||
           condeferrable::text || '|' || condeferred::text || '|' || convalidated::text || '|' || pg_get_constraintdef(oid)
    FROM pg_constraint WHERE connamespace IN (SELECT oid FROM scope)
    UNION ALL
    SELECT 'index|' || indexrelid::regclass::text || '|' || pg_get_indexdef(indexrelid)
    FROM pg_index WHERE indrelid IN (SELECT oid FROM pg_class WHERE relnamespace IN (SELECT oid FROM scope))
    UNION ALL
    SELECT 'trigger|' || tgrelid::regclass::text || '|' || tgname::text || '|' || tgenabled::text || '|' || pg_get_triggerdef(oid)
    FROM pg_trigger WHERE NOT tgisinternal
      AND tgrelid IN (SELECT oid FROM pg_class WHERE relnamespace IN (SELECT oid FROM scope))
    UNION ALL
    SELECT 'function|' || p.oid::regprocedure::text || '|' || pg_get_functiondef(p.oid)
    FROM pg_proc p WHERE p.pronamespace IN (SELECT oid FROM scope) AND p.prokind IN ('f', 'p')
)
SELECT md5(coalesce(string_agg(definition, E'\n' ORDER BY definition), '')) FROM definitions;
'@)
    return ($rows -join "`n") + "`nSTRUCTURE|" + ($structure -join "`n")
}

function Get-RolesSnapshot([hashtable]$Cluster) {
    return (@(Invoke-TestSql $Cluster 'postgres' @'
SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole,
       md5(coalesce(rolpassword, ''))
FROM pg_authid WHERE rolname IN ('controlplus_app', 'controlplus_backup') ORDER BY rolname;
'@) -join "`n")
}

function Stop-TestApi([hashtable]$Context) {
    $process = $null
    if ($Context.ContainsKey('TestApiProcess')) { $process = $Context.TestApiProcess }
    elseif ($Context.ContainsKey('ApiProcess')) { $process = $Context.ApiProcess }
    if ($null -eq $process) { return }
    try {
        if (-not $process.HasExited) {
            # El objeto es el proceso devuelto por este intento aislado, nunca un PID buscado por nombre.
            $process.Kill()
            $process.WaitForExit(15000) | Out-Null
            Assert-InstallerTest $process.HasExited 'La API temporal no terminó.'
        }
    }
    finally { $process.Dispose() }
}

try {
    foreach ($tool in @('initdb.exe', 'pg_ctl.exe', 'psql.exe', 'pg_dump.exe', 'pg_restore.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $PgBinDirectory $tool) -PathType Leaf)) {
            throw ('Falta una herramienta de PostgreSQL 18: ' + $tool)
        }
    }
    $package = (Resolve-Path -LiteralPath $PackageDirectory -ErrorAction Stop).ProviderPath
    $manifestPath = Join-Path $package 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'El paquete no contiene manifest.json.' }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-InstallerTest ($manifest.schemaVersion -eq 1) 'Versión de manifiesto inesperada.'
    Assert-InstallerTest (@($manifest.expectedMigrations).Count -gt 0) 'El manifiesto no define el historial esperado.'
    New-Item -ItemType Directory -Path $testRoot -ErrorAction Stop | Out-Null
    [IO.File]::WriteAllText((Join-Path $testRoot 'installer-test.marker'), $testId, (New-Object Text.UTF8Encoding($false)))

    # El parser valida también los archivos que el usuario ejecutará al abrir el instalador.
    $scripts = @(Get-ChildItem -LiteralPath $package -Filter '*.ps1' -File)
    Assert-InstallerTest ($scripts.Count -gt 0) 'No hay scripts para analizar en el paquete.'
    foreach ($scriptFile in $scripts) {
        $tokens = $null; $parseErrors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName, [ref]$tokens, [ref]$parseErrors)
        Assert-InstallerTest (@($parseErrors).Count -eq 0) ('Hay un error de sintaxis en ' + $scriptFile.Name + '.')
    }
    $recoveryScripts = @(Get-ChildItem -LiteralPath (Join-Path $package 'recovery') -Filter '*.ps1' -File -Recurse)
    Assert-InstallerTest ($recoveryScripts.Count -ge 7) 'La herramienta de recuperacion no contiene todos sus scripts.'
    foreach ($scriptFile in $recoveryScripts) {
        $tokens = $null; $parseErrors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName, [ref]$tokens, [ref]$parseErrors)
        Assert-InstallerTest (@($parseErrors).Count -eq 0) ('Hay un error de sintaxis en recuperacion: ' + $scriptFile.Name + '.')
    }
    . (Join-Path $package 'Install-ControlPlus.Core.ps1')
    Assert-InstallerTest ($manifest.productVersion -is [string] -and (Test-ControlPlusProductVersion $manifest.productVersion)) 'Versión del producto no válida.'
    if ($ExpectedProductVersion) {
        Assert-InstallerTest ((Test-ControlPlusProductVersion $ExpectedProductVersion) -and $manifest.productVersion -ceq $ExpectedProductVersion) 'La versión del producto no coincide con la solicitada.'
    }
    Assert-InstallerTest ((Get-Content -LiteralPath (Join-Path $package 'VERSION.txt') -Encoding UTF8) -join "`n" -ceq
        ("ControlPlus " + $manifest.productVersion + "`nCommit: " + $manifest.sourceCommit)) 'VERSION.txt no identifica este producto y commit.'

    # 1. Instalación nueva y vacía, seguida de un rechazo conservador de un segundo intento.
    $fresh = New-IsolatedCluster 'fresh'
    $freshContext = New-TestContext $fresh 'first'
    $request = New-TestRequest
    $installed = Invoke-ControlPlusInstallation -Request $request -PackageDirectory $package -TestContext $freshContext
    if ($installed.TestApiProcess) { $freshContext.TestApiProcess = $installed.TestApiProcess }
    elseif ($installed.ApiProcess) { $freshContext.TestApiProcess = $installed.ApiProcess }
    Assert-InstallerTest ($installed.Message -eq 'CONTROLPLUS_INSTALLATION_OK') 'No se confirmó la instalación vacía.'
    Assert-NoRequestSecrets ([string]$installed.Message) $request
    $history = @(Invoke-TestSql $fresh $freshContext.DatabaseName 'SELECT "MigrationId" FROM public."__EFMigrationsHistory" ORDER BY "MigrationId";')
    Assert-InstallerTest (($history -join "`n") -ceq (@($manifest.expectedMigrations) -join "`n")) 'El historial no coincide exactamente con el paquete.'
    $empty = @(Invoke-TestSql $fresh $freshContext.DatabaseName @'
SELECT (SELECT count(*) FROM catalogo.producto),
       (SELECT count(*) FROM catalogo.cliente),
       (SELECT count(*) FROM ventas.venta),
       (SELECT count(*) FROM ventas.apartado);
'@)
    Assert-InstallerTest ($empty.Count -eq 1 -and $empty[0] -ceq '0|0|0|0') 'Se agregaron datos comerciales o de muestra a la instalación.'
    $apiUrl = 'http://127.0.0.1:' + $freshContext.ApiPort
    $health = Invoke-RestMethod -Method Get -Uri ($apiUrl + '/api/health') -TimeoutSec 20
    Assert-InstallerTest ($health.status -ceq 'healthy' -and $health.version -ceq $manifest.productVersion) 'La API publicada no identifica la versión del paquete.'
    $loginBody = @{ userName = $request.AdminUserName; password = $request.AdminPassword } | ConvertTo-Json -Compress
    $login = Invoke-RestMethod -Method Post -Uri ($apiUrl + '/api/auth/login') -ContentType 'application/json' -Body $loginBody -TimeoutSec 20
    Assert-InstallerTest (-not [string]::IsNullOrWhiteSpace($login.accessToken)) 'El Administrador no puede iniciar sesión.'
    $headers = @{ Authorization = ('Bearer ' + $login.accessToken) }
    $cash = Invoke-RestMethod -Method Get -Uri ($apiUrl + '/api/cash/state') -Headers $headers -TimeoutSec 20
    Assert-InstallerTest ([bool]$cash.isConfigured) 'La caja no quedó configurada.'
    $backupStatus = Invoke-RestMethod -Method Get -Uri ($apiUrl + '/api/backups/status') -Headers $headers -TimeoutSec 20
    Assert-InstallerTest ([bool]$backupStatus.serviceEnabled) 'El servicio de respaldos no quedó preparado al posponer los destinos.'
    Assert-InstallerTest (@($backupStatus.destinations | Where-Object { -not $_.passphraseConfigured }).Count -eq 0) 'La clave de cifrado no quedó disponible para configurar los destinos después.'
    Assert-InstallerTest (@($backupStatus.destinations | Where-Object { $_.active }).Count -eq 0) 'Se activó un destino de respaldo que todavía no fue elegido.'
    # Detener solo esta API evita que un respaldo programado legítimo cambie el historial mientras
    # comparamos el rechazo. La segunda instalación debe fallar antes de iniciar otra API.
    Stop-TestApi $freshContext
    [void]$freshContext.Remove('TestApiProcess')

    # 2. Recuperacion real aislada: prepara una copia separada, cambia el estado actual y confirma
    # el intercambio. Luego fuerza una falla posterior al intercambio y acredita el rollback.
    . (Join-Path $package 'recovery\Recovery.Core.ps1')
    $recoveryRoot = Join-Path $fresh.Root 'recovery-state'
    $recoveryContext = @{
        PgBinDirectory = $script:PgBinDirectory; PgPort = $fresh.Port; ApiPort = $freshContext.ApiPort
        DatabaseName = $freshContext.DatabaseName; InstallDirectory = $freshContext.InstallDirectory
        DataDirectory = $freshContext.DataDirectory; RecoveryDirectory = $recoveryRoot
        ApiSourceDirectory = $freshContext.InstallDirectory; ExistingInstallation = $true; SkipWindowsService = $true
    }
    $testContexts.Add($recoveryContext)
    $testContexts.Add($recoveryContext)
    $backupFile = Join-Path $fresh.Root 'before-change.dump'
    $null = Invoke-ControlPlusInstallerPgProcess -FilePath (Join-Path $script:PgBinDirectory 'pg_dump.exe') -Arguments @(
        '-w','-h','127.0.0.1','-p',[string]$fresh.Port,'-U','postgres','-d',$freshContext.DatabaseName,'-Fc','-f',$backupFile
    ) -Password $request.PostgresPassword -TimeoutSeconds 900 -FailureMessage 'No se pudo crear la copia aislada para recuperacion.'
    $originalBusiness = @(Invoke-TestSql $fresh $freshContext.DatabaseName 'SELECT nombre_comercial FROM configuracion.establecimiento;')[0]
    Invoke-TestSql $fresh $freshContext.DatabaseName "UPDATE configuracion.establecimiento SET nombre_comercial='Estado posterior a la copia';" | Out-Null
    $recoveryRequest = @{ BackupFile=$backupFile; BackupPassphrase=''; PostgresPassword=$request.PostgresPassword; OriginalConfigurationPath='' }
    $prepared = Prepare-ControlPlusRecovery -Request $recoveryRequest -PackageDirectory $package -TestContext $recoveryContext
    Assert-InstallerTest ($prepared.code -ceq 'RECOVERY_PREPARED' -and $prepared.ReplacesExisting) 'La copia no quedo preparada por separado.'
    Assert-InstallerTest ($prepared.Summary.EstablishmentName -ceq $originalBusiness) 'El resumen no corresponde a la copia elegida.'
    $applied = Complete-ControlPlusRecovery -Request @{ReceiptId=$prepared.ReceiptId;Confirmation='RESTAURAR';PostgresPassword=$request.PostgresPassword} -PackageDirectory $package -TestContext $recoveryContext
    Assert-InstallerTest ($applied.code -ceq 'CONTROLPLUS_RECOVERY_OK' -and $applied.PreviousDatabase -match '^controlplus_test_[a-f0-9]{32}$') 'La recuperacion no conservo la base anterior.'
    Assert-InstallerTest (@(Invoke-TestSql $fresh $freshContext.DatabaseName 'SELECT nombre_comercial FROM configuracion.establecimiento;')[0] -ceq $originalBusiness) 'La copia confirmada no se convirtio en la base activa.'
    $freshContext.TestApiProcess = $recoveryContext.TestApiProcess
    Stop-TestApi $freshContext
    [void]$freshContext.Remove('TestApiProcess'); [void]$recoveryContext.Remove('TestApiProcess')

    $rollbackDump = Join-Path $fresh.Root 'before-rollback-test.dump'
    $null = Invoke-ControlPlusInstallerPgProcess -FilePath (Join-Path $script:PgBinDirectory 'pg_dump.exe') -Arguments @(
        '-w','-h','127.0.0.1','-p',[string]$fresh.Port,'-U','postgres','-d',$freshContext.DatabaseName,'-Fc','-f',$rollbackDump
    ) -Password $request.PostgresPassword -TimeoutSeconds 900 -FailureMessage 'No se pudo crear la copia para probar rollback.'
    Invoke-TestSql $fresh $freshContext.DatabaseName "UPDATE configuracion.establecimiento SET nombre_comercial='Estado que debe conservarse';" | Out-Null
    $rollbackRequest = @{ BackupFile=$rollbackDump; BackupPassphrase=''; PostgresPassword=$request.PostgresPassword; OriginalConfigurationPath='' }
    $rollbackPrepared = Prepare-ControlPlusRecovery -Request $rollbackRequest -PackageDirectory $package -TestContext $recoveryContext
    $recoveryContext.FailAfterSwap = $true
    $rolledBack = $false
    try {
        $null = Complete-ControlPlusRecovery -Request @{ReceiptId=$rollbackPrepared.ReceiptId;Confirmation='RESTAURAR';PostgresPassword=$request.PostgresPassword} -PackageDirectory $package -TestContext $recoveryContext
    }
    catch { $rolledBack = $_.Exception.Message -ceq 'RECOVERY_APPLY_FAILED_ROLLED_BACK' }
    Assert-InstallerTest $rolledBack 'La falla posterior al intercambio no confirmo el rollback.'
    Assert-InstallerTest (@(Invoke-TestSql $fresh $freshContext.DatabaseName 'SELECT nombre_comercial FROM configuracion.establecimiento;')[0] -ceq 'Estado que debe conservarse') 'El rollback no repuso la base activa anterior.'
    [void]$recoveryContext.Remove('FailAfterSwap')
    $expiredReceipt = Read-ControlPlusRecoveryReceipt $rollbackPrepared.ReceiptId $package $recoveryContext
    $expiredReceipt.PreparedAtUtc = [DateTime]::UtcNow.AddDays(-2).ToString('o')
    Save-ControlPlusRecoveryReceipt $expiredReceipt.Root $expiredReceipt
    $expiredRejected = $false
    try { $null = Read-ControlPlusRecoveryReceipt $rollbackPrepared.ReceiptId $package $recoveryContext }
    catch { $expiredRejected = $_.Exception.Message -ceq 'RECOVERY_PREPARATION_CHANGED' }
    Assert-InstallerTest $expiredRejected 'Una preparacion vencida no debe poder aplicarse.'
    $expiredReceipt = Read-ControlPlusRecoveryReceipt $rollbackPrepared.ReceiptId $package $recoveryContext
    $expiredReceipt.PreparedAtUtc = [DateTime]::UtcNow.AddDays(-2).ToString('o')
    Save-ControlPlusRecoveryReceipt $expiredReceipt.Root $expiredReceipt
    $expiredRejected = $false
    try { $null = Read-ControlPlusRecoveryReceipt $rollbackPrepared.ReceiptId $package $recoveryContext }
    catch { $expiredRejected = $_.Exception.Message -ceq 'RECOVERY_PREPARATION_CHANGED' }
    Assert-InstallerTest $expiredRejected 'Una preparacion vencida no debe poder aplicarse.'
    $discarded = Discard-ControlPlusRecovery -Request @{ReceiptId=$rollbackPrepared.ReceiptId;PostgresPassword=$request.PostgresPassword} -PackageDirectory $package -TestContext $recoveryContext
    Assert-InstallerTest ($discarded.code -ceq 'RECOVERY_DISCARDED') 'La preparacion fallida no se pudo descartar de forma explicita.'
    $freshContext.TestApiProcess = $recoveryContext.TestApiProcess
    Stop-TestApi $freshContext
    [void]$freshContext.Remove('TestApiProcess'); [void]$recoveryContext.Remove('TestApiProcess')

    # Recuperacion en otro equipo: cluster, roles, configuracion y API completamente nuevos.
    $other = New-IsolatedCluster 'recovery-new-computer'
    $otherContext = New-TestContext $other 'recovered'
    $otherContext.RecoveryDirectory = Join-Path $other.Root 'recovery-state'
    $otherContext.ApiSourceDirectory = Join-Path $package 'api'
    $otherContext.ExistingInstallation = $false
    $otherRequest = @{BackupFile=$backupFile;BackupPassphrase=(New-TestSecret);PostgresPassword=(New-TestSecret);OriginalConfigurationPath=''}
    $otherPrepared = Prepare-ControlPlusRecovery -Request $otherRequest -PackageDirectory $package -TestContext $otherContext
    Assert-InstallerTest (-not $otherPrepared.ReplacesExisting) 'El equipo nuevo no debe anunciar reemplazo de una instalacion.'
    $otherContext.FailAfterFiles=$true
    $newFilesRolledBack=$false
    try { $null=Complete-ControlPlusRecovery -Request @{ReceiptId=$otherPrepared.ReceiptId;Confirmation='RESTAURAR';PostgresPassword=$otherRequest.PostgresPassword} -PackageDirectory $package -TestContext $otherContext }
    catch { $newFilesRolledBack=$_.Exception.Message -ceq 'RECOVERY_APPLY_FAILED_ROLLED_BACK' }
    Assert-InstallerTest $newFilesRolledBack 'El fallo tras copiar archivos en equipo nuevo debe revertir la base.'
    Assert-InstallerTest (-not (Test-Path -LiteralPath $otherContext.InstallDirectory) -and -not (Test-Path -LiteralPath $otherContext.DataDirectory)) 'Los archivos fallidos deben conservarse en el recibo para permitir reintentar.'
    [void]$otherContext.Remove('FailAfterFiles')
    $otherApplied = Complete-ControlPlusRecovery -Request @{ReceiptId=$otherPrepared.ReceiptId;Confirmation='RESTAURAR';PostgresPassword=$otherRequest.PostgresPassword} -PackageDirectory $package -TestContext $otherContext
    Assert-InstallerTest ($otherApplied.code -ceq 'CONTROLPLUS_RECOVERY_OK' -and -not $otherApplied.PreviousDatabase) 'La recuperacion en otro equipo no termino.'
    Assert-InstallerTest (@(Invoke-TestSql $other $otherContext.DatabaseName 'SELECT nombre_comercial FROM configuracion.establecimiento;')[0] -ceq $originalBusiness) 'El equipo nuevo no recupero el negocio de la copia.'
    $otherConfiguration = Get-Content -LiteralPath (Join-Path $otherContext.DataDirectory 'api-secrets.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-InstallerTest ($otherConfiguration.Backup.EncryptionPassphrase -ceq $otherRequest.BackupPassphrase) 'La clave de futuras copias debe ser la elegida por el operador.'
    $otherConfiguration=$null; $otherRequest=$null
    Stop-TestApi $otherContext

    # Recuperacion en otro equipo: cluster, roles, configuracion y API completamente nuevos.
    $other = New-IsolatedCluster 'recovery-new-computer'
    $otherContext = New-TestContext $other 'recovered'
    $otherContext.RecoveryDirectory = Join-Path $other.Root 'recovery-state'
    $otherContext.ApiSourceDirectory = Join-Path $package 'api'
    $otherContext.ExistingInstallation = $false
    $otherRequest = @{BackupFile=$backupFile;BackupPassphrase=(New-TestSecret);PostgresPassword=(New-TestSecret);OriginalConfigurationPath=''}
    $otherPrepared = Prepare-ControlPlusRecovery -Request $otherRequest -PackageDirectory $package -TestContext $otherContext
    Assert-InstallerTest (-not $otherPrepared.ReplacesExisting) 'El equipo nuevo no debe anunciar reemplazo de una instalacion.'
    $otherApplied = Complete-ControlPlusRecovery -Request @{ReceiptId=$otherPrepared.ReceiptId;Confirmation='RESTAURAR';PostgresPassword=$otherRequest.PostgresPassword} -PackageDirectory $package -TestContext $otherContext
    Assert-InstallerTest ($otherApplied.code -ceq 'CONTROLPLUS_RECOVERY_OK' -and -not $otherApplied.PreviousDatabase) 'La recuperacion en otro equipo no termino.'
    Assert-InstallerTest (@(Invoke-TestSql $other $otherContext.DatabaseName 'SELECT nombre_comercial FROM configuracion.establecimiento;')[0] -ceq $originalBusiness) 'El equipo nuevo no recupero el negocio de la copia.'
    $otherConfiguration = Get-Content -LiteralPath (Join-Path $otherContext.DataDirectory 'api-secrets.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-InstallerTest ($otherConfiguration.Backup.EncryptionPassphrase -ceq $otherRequest.BackupPassphrase) 'La clave de futuras copias debe ser la elegida por el operador.'
    $otherConfiguration=$null; $otherRequest=$null
    Stop-TestApi $otherContext

    # 3. Una instalacion repetida sigue rechazandose despues de recuperar, sin cambiar filas ni roles.
    $beforeRows = Get-LogicalSnapshot $fresh $freshContext.DatabaseName
    $beforeRoles = Get-RolesSnapshot $fresh
    $retryContext = New-TestContext $fresh 'retry' $freshContext.DatabaseName
    Assert-InstallationRejected $request $retryContext 'El segundo intento debía rechazar la base ya existente.'
    Assert-InstallerTest ((Get-LogicalSnapshot $fresh $freshContext.DatabaseName) -ceq $beforeRows) 'El rechazo cambió filas de la instalación existente.'
    Assert-InstallerTest ((Get-RolesSnapshot $fresh) -ceq $beforeRoles) 'El rechazo cambió credenciales o privilegios de los roles existentes.'
    $login = $null; $loginBody = $null; $headers = $null; $request = $null

    # 4. Una base sin historial y con una fila ajena nunca se considera una instalación vacía.
    $existing = New-IsolatedCluster 'existing-database'
    $existingContext = New-TestContext $existing 'blocked'
    Invoke-TestSql $existing 'postgres' ('CREATE DATABASE ' + $existingContext.DatabaseName + ';') | Out-Null
    Invoke-TestSql $existing $existingContext.DatabaseName "CREATE TABLE public.installer_sentinel (id integer PRIMARY KEY, value text NOT NULL); INSERT INTO public.installer_sentinel VALUES (1, 'conservar');" | Out-Null
    $sentinelBefore = Get-LogicalSnapshot $existing $existingContext.DatabaseName
    $request = New-TestRequest
    Assert-InstallationRejected $request $existingContext 'El instalador debía rechazar incluso una base existente sin migraciones.'
    Assert-InstallerTest ((Get-LogicalSnapshot $existing $existingContext.DatabaseName) -ceq $sentinelBefore) 'El rechazo modificó o eliminó los datos de la base previa.'
    $noRoles = @(Invoke-TestSql $existing 'postgres' "SELECT count(*) FROM pg_roles WHERE rolname IN ('controlplus_app', 'controlplus_backup');")
    Assert-InstallerTest ($noRoles.Count -eq 1 -and $noRoles[0] -ceq '0') 'El rechazo por base existente creó roles.'

    # 5. Tampoco se cambian roles preexistentes aunque todavía no haya base de aplicación.
    $roles = New-IsolatedCluster 'existing-roles'
    $rolesContext = New-TestContext $roles 'blocked'
    $rolePassword = New-TestSecret
    Invoke-TestSql $roles 'postgres' ("CREATE ROLE controlplus_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD '$rolePassword'; CREATE ROLE controlplus_backup NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE;") | Out-Null
    $rolePassword = $null
    $rolesBefore = Get-RolesSnapshot $roles
    Assert-InstallationRejected (New-TestRequest) $rolesContext 'El instalador debía rechazar los roles preexistentes.'
    Assert-InstallerTest ((Get-RolesSnapshot $roles) -ceq $rolesBefore) 'El rechazo modificó un rol previo.'
    $noDatabase = @(Invoke-TestSql $roles 'postgres' ("SELECT count(*) FROM pg_database WHERE datname = '" + $rolesContext.DatabaseName + "';"))
    Assert-InstallerTest ($noDatabase.Count -eq 1 -and $noDatabase[0] -ceq '0') 'El rechazo por roles previos creó una base.'

    # 6. La validación de entrada tampoco debe emitir los valores secretos suministrados.
    $invalidRequest = New-TestRequest
    $invalidRequest.AdminPasswordConfirmation = 'no-coincide'
    $invalidContext = New-TestContext $existing 'invalid-input'
    Assert-InstallationRejected $invalidRequest $invalidContext 'Una confirmación de contraseña inválida debía rechazarse.'
    $invalidDatabase = @(Invoke-TestSql $existing 'postgres' ("SELECT count(*) FROM pg_database WHERE datname = '" + $invalidContext.DatabaseName + "';"))
    Assert-InstallerTest ($invalidDatabase.Count -eq 1 -and $invalidDatabase[0] -ceq '0') 'La entrada inválida creó una base.'
    $invalidRoles = @(Invoke-TestSql $existing 'postgres' "SELECT count(*) FROM pg_roles WHERE rolname IN ('controlplus_app', 'controlplus_backup');")
    Assert-InstallerTest ($invalidRoles.Count -eq 1 -and $invalidRoles[0] -ceq '0') 'La entrada inválida creó roles.'
    $invalidRequest = $null; $request = $null
    $completed = $true
}
finally {
    $cleanupFailed = $false
    foreach ($context in $testContexts) {
        try { Stop-TestApi $context }
        catch { $cleanupFailed = $true }
    }
    foreach ($cluster in $testClusters) {
        if (-not $cluster.Started) { continue }
        try {
            Assert-TestCluster $cluster
            $stopped = Invoke-IsolatedProcess (Join-Path $PgBinDirectory 'pg_ctl.exe') @(
                '-D', $cluster.DataDirectory, '-m', 'fast', '-w', 'stop')
            if ($stopped.ExitCode -ne 0) {
                $status = Invoke-IsolatedProcess (Join-Path $PgBinDirectory 'pg_ctl.exe') @('-D', $cluster.DataDirectory, 'status')
                if ($status.ExitCode -eq 3) { $cluster.Started = $false }
                else { $cleanupFailed = $true }
            }
            else { $cluster.Started = $false }
        }
        catch { $cleanupFailed = $true }
    }
    # Solo se borra el árbol propio, con su marcador, después de detener todos sus procesos.
    if (Test-Path -LiteralPath $testRoot) {
        $resolved = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $testRoot).ProviderPath).TrimEnd('\', '/')
        $temp = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $marker = Join-Path $resolved 'installer-test.marker'
        $owned = $resolved.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase) -and
            ([IO.Path]::GetFileName($resolved) -ceq ('ControlPlus-InstallerTest-' + $testId)) -and
            (Test-Path -LiteralPath $marker -PathType Leaf)
        if ($owned) { $owned = ([IO.File]::ReadAllText($marker) -ceq $testId) }
        if (-not $owned) { $cleanupFailed = $true }
        if ($owned -and -not $cleanupFailed) { Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop }
    }
    if ($cleanupFailed) { throw 'No se confirmó la limpieza completa del entorno aislado; no se borraron sus archivos.' }
}

if ($completed) {
    Write-Host ('CONTROLPLUS_INSTALLER_TESTS_OK checks=' + $checks)
    Write-Host 'Instalación vacía, acceso, caja, historial y rechazos conservadores verificados; entorno temporal eliminado.'
}
