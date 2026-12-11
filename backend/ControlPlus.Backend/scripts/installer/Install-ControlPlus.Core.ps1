#requires -Version 5.1
# Funciones compartidas del instalador nuevo. Cargar este archivo no instala ni conecta a PostgreSQL.

function Test-ControlPlusProductVersion {
    param([AllowNull()][AllowEmptyString()][string]$Version)
    # Admite manifiestos históricos y el formato visible de las nuevas entregas.
    return $Version -cmatch '\A[0-9]{2}\.[0-9]{2}\.[0-9]{2}\z' -or $Version -cmatch '\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z'
}

function Get-ControlPlusPackageProductVersion {
    param([Parameter(Mandatory = $true)][string]$FrontendDirectory)
    # ConvertFrom-Json de PowerShell 5.1 rechaza la clave vacía packages[""] del lockfile.
    # El lector de .NET conserva ese objeto para comprobar la versión raíz sin cambiar el archivo.
    Add-Type -AssemblyName System.Web.Extensions
    $reader = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $reader.MaxJsonLength = 16777216
    try {
        $package = $reader.DeserializeObject([IO.File]::ReadAllText((Join-Path $FrontendDirectory 'package.json'), [Text.Encoding]::UTF8))
        $lock = $reader.DeserializeObject([IO.File]::ReadAllText((Join-Path $FrontendDirectory 'package-lock.json'), [Text.Encoding]::UTF8))
    }
    catch { throw 'No se pudo leer la versión del producto en package.json y package-lock.json.' }
    if ($package -isnot [Collections.IDictionary] -or $package['version'] -isnot [string] -or
        $package['version'] -cnotmatch '\A(0|[1-9][0-9]?)(\.(0|[1-9][0-9]?)){2}\z') {
        throw 'frontend/package.json debe definir una versión semántica válida del producto (por ejemplo, 1.0.0).'
    }
    $version = $package['version']
    if ($lock -isnot [Collections.IDictionary] -or $lock['version'] -isnot [string] -or
        $lock['version'] -cne $version -or $lock['packages'] -isnot [Collections.IDictionary] -or
        $lock['packages'][''] -isnot [Collections.IDictionary] -or
        $lock['packages']['']['version'] -isnot [string] -or $lock['packages']['']['version'] -cne $version) {
        throw 'La versión de package-lock.json y la de su paquete raíz deben coincidir con frontend/package.json.'
    }
    return (($version.Split('.') | ForEach-Object { $_.PadLeft(2, '0') }) -join '.')
}

function Write-ControlPlusInstallerProgress {
    param([string]$Stage, [string]$Message, [int]$Percent)
    $event = @{ type = 'progress'; stage = $Stage; message = $Message; percent = $Percent }
    [Console]::Out.WriteLine(($event | ConvertTo-Json -Compress))
    [Console]::Out.Flush()
}

function New-ControlPlusInstallerSecret {
    param([int]$Bytes = 48)
    $buffer = New-Object byte[] $Bytes
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($buffer); return [Convert]::ToBase64String($buffer).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
    finally { $generator.Dispose(); [Array]::Clear($buffer, 0, $buffer.Length) }
}

function ConvertTo-ControlPlusInstallerArgument {
    param([AllowEmptyString()][string]$Value)
    # Quoting de CommandLineToArgvW, sin invocar cmd.exe ni otro intérprete.
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $quoted = '"'; $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') { $slashes++; continue }
        if ($character -eq '"') { $quoted += ('\' * ($slashes * 2 + 1)) + '"' }
        else { $quoted += ('\' * $slashes) + $character }
        $slashes = 0
    }
    return $quoted + ('\' * ($slashes * 2)) + '"'
}

function New-ControlPlusInstallerProcess {
    param([string]$FilePath, [string[]]$Arguments, [hashtable]$Environment = @{}, [string]$WorkingDirectory)
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $FilePath
    $start.Arguments = (($Arguments | ForEach-Object { ConvertTo-ControlPlusInstallerArgument ([string]$_) }) -join ' ')
    $start.UseShellExecute = $false; $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    $start.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
    if ($start.PSObject.Properties['StandardInputEncoding']) { $start.StandardInputEncoding = New-Object Text.UTF8Encoding($false) }
    if ($WorkingDirectory) { $start.WorkingDirectory = $WorkingDirectory }
    # No heredar destinos, credenciales o modos de ejecución de una consola de desarrollo.
    foreach ($key in @($start.EnvironmentVariables.Keys)) {
        if ([string]$key -match '^(?i:PG|ASPNETCORE_|DOTNET_|ConnectionStrings__|Jwt__|Installation__|Backup__|Security__|CONTROLPLUS_)') {
            $start.EnvironmentVariables.Remove([string]$key)
        }
    }
    foreach ($key in $Environment.Keys) { $start.EnvironmentVariables[[string]$key] = [string]$Environment[$key] }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $start
    return $process
}

function Invoke-ControlPlusInstallerProcess {
    param([string]$FilePath, [string[]]$Arguments, [hashtable]$Environment = @{},
        [AllowEmptyString()][string]$InputText = '', [string]$WorkingDirectory, [int]$TimeoutSeconds = 180,
        [string]$FailureMessage = 'No se pudo completar una herramienta de la instalación.')
    $process = New-ControlPlusInstallerProcess $FilePath $Arguments $Environment $WorkingDirectory
    try {
        if (-not $process.Start()) { throw $FailureMessage }
        $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
        # .NET Framework de PS5.1 no expone StandardInputEncoding: enviar bytes UTF-8 al pipe.
        $inputBytes = [Text.Encoding]::UTF8.GetBytes($InputText)
        try { $process.StandardInput.BaseStream.Write($inputBytes, 0, $inputBytes.Length); $process.StandardInput.BaseStream.Flush() }
        finally { [Array]::Clear($inputBytes, 0, $inputBytes.Length); $process.StandardInput.Close() }
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { }
            throw $FailureMessage
        }
        $output = $stdout.GetAwaiter().GetResult(); $ignoredError = $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) { throw $FailureMessage }
        return $output
    }
    catch { throw $FailureMessage }
    finally { $ignoredError = $null; $process.Dispose() }
}

function Assert-ControlPlusInstallerPlainPath {
    param([string]$Path)
    if ($Path -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\/]+[\\/][^\\/]+)' -or $Path -match '[\x00-\x1f]') { throw 'Una ruta de la instalación no es válida.' }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $current = $full
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'No se admiten enlaces o redirecciones en las rutas de instalación.' }
        }
        $parent = [IO.Path]::GetDirectoryName($current)
        if ($parent -eq $current) { break }
        $current = $parent
    }
    return $full
}

function Assert-ControlPlusInstallerTempPath {
    param([string]$Path)
    $full = Assert-ControlPlusInstallerPlainPath $Path
    $temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
    if (-not $full.StartsWith($temp + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'El modo de prueba solo permite directorios propios dentro de TEMP.'
    }
    return $full
}

function Assert-ControlPlusExistingPostgreSqlPassword {
    param([AllowNull()][AllowEmptyString()][string]$Password)
    # La clave ya pertenece a otro servidor: no recortarla ni imponerle la regla de una clave nueva.
    if ([string]::IsNullOrEmpty($Password) -or $Password -match '\x00') { throw 'POSTGRES_PASSWORD_REQUIRED' }
}

function Get-ControlPlusPostgreSqlCheckFailure {
    param([string]$Code)
    $messages = @{
        POSTGRES_PASSWORD_REQUIRED = 'Escribe la contraseña actual del usuario postgres. No crees una contraseña nueva.'
        POSTGRES_CHECK_REQUEST_INVALID = 'Los datos de la comprobación no son válidos. Cierra y vuelve a abrir el instalador.'
        POSTGRES_CONNECTION_FAILED = 'No se pudo comprobar el acceso a PostgreSQL. Revisa la contraseña actual del usuario postgres y que el servicio esté iniciado.'
        POSTGRES_VERSION_UNSUPPORTED = 'Se necesita PostgreSQL 18. Revisa la versión del servidor antes de continuar.'
        POSTGRES_ADMIN_REQUIRED = 'La cuenta postgres necesita permisos de administrador de PostgreSQL (superusuario) para preparar ControlPlus.'
        POSTGRES_NOT_READY = 'PostgreSQL 18 no está listo. Revisa que su servicio esté iniciado y que sus herramientas estén completas.'
        POSTGRES_TEST_CONTEXT_INVALID = 'La comprobación de prueba necesita una carpeta temporal y un puerto aislado.'
        POSTGRES_PACKAGE_INVALID = 'No se pudo comprobar el paquete. Extrae de nuevo el ZIP completo de ControlPlus y vuelve a abrir Instalar.'
    }
    if ($messages.ContainsKey($Code)) { return @{ code = $Code; message = $messages[$Code] } }
    return $null
}

function Test-ControlPlusPostgreSqlConnection {
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Password, [hashtable]$TestContext)
    Assert-ControlPlusExistingPostgreSqlPassword $Password
    $testMode = $null -ne $TestContext
    $context = @{ PgBinDirectory = 'C:\Program Files\PostgreSQL\18\bin'; PgPort = 5432 }
    $expectedData = $null
    if ($testMode) {
        foreach ($key in @('PgBinDirectory','PgPort','PgDataDirectory')) {
            if (-not $TestContext.ContainsKey($key)) { throw 'POSTGRES_TEST_CONTEXT_INVALID' }
        }
        $port = 0
        if (-not [int]::TryParse([string]$TestContext.PgPort, [ref]$port) -or $port -lt 1024 -or
            $port -gt 65535 -or $port -in @(5432,5000)) { throw 'POSTGRES_TEST_CONTEXT_INVALID' }
        try {
            $context.PgBinDirectory = Assert-ControlPlusInstallerPlainPath ([string]$TestContext.PgBinDirectory)
            $expectedData = Assert-ControlPlusInstallerTempPath ([string]$TestContext.PgDataDirectory)
        }
        catch { throw 'POSTGRES_TEST_CONTEXT_INVALID' }
        $context.PgPort = $port
    }
    else {
        # El trabajador carga el helper de dependencias; cargar Core por sí solo no descubre servicios.
        try { if ((Get-ControlPlusPostgreSqlPlan) -cne 'Existing') { throw 'POSTGRES_NOT_READY' } }
        catch { throw 'POSTGRES_NOT_READY' }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $context.PgBinDirectory 'psql.exe') -PathType Leaf)) { throw 'POSTGRES_NOT_READY' }
    # Solo GUC de la conexión a postgres. No se consulta la base ni los roles de ControlPlus y no hay DDL.
    $sql = "SHOW server_version_num;`nSHOW is_superuser;"
    if ($testMode) { $sql += "`nSHOW data_directory;" }
    $output = Invoke-ControlPlusInstallerSql $context 'postgres' $sql $Password 'POSTGRES_CONNECTION_FAILED' -TimeoutSeconds 15
    $rows = @($output -split '\r?\n' | Where-Object { $_.Trim() -ne '' })
    $expectedRows = if ($testMode) { 3 } else { 2 }
    if ($rows.Count -ne $expectedRows -or $rows[0] -notmatch '^18[0-9]{4}$') { throw 'POSTGRES_VERSION_UNSUPPORTED' }
    if ($rows[1] -cne 'on') { throw 'POSTGRES_ADMIN_REQUIRED' }
    if ($testMode) {
        try { $actualData = Assert-ControlPlusInstallerTempPath $rows[2] }
        catch { throw 'POSTGRES_TEST_CONTEXT_INVALID' }
        if ($actualData -ine $expectedData) { throw 'POSTGRES_TEST_CONTEXT_INVALID' }
    }
    return @{ Code = 'POSTGRES_CONNECTION_OK'; Message = 'Acceso a PostgreSQL confirmado. Se conservará la contraseña actual.'; ServerMajorVersion = 18 }
}

function Assert-ControlPlusInstallerRequest {
    param([hashtable]$Request)
    $required = @('EstablishmentName', 'AdminUserName', 'AdminDisplayName', 'AdminPassword',
        'AdminPasswordConfirmation', 'PostgresPassword', 'ConfigureBackupsLater')
    foreach ($key in $required) {
        if (-not $Request.ContainsKey($key)) { throw 'Faltan datos obligatorios del formulario de instalación.' }
    }
    foreach ($field in @(@('EstablishmentName',200), @('AdminUserName',100), @('AdminDisplayName',200))) {
        $value = [string]$Request[$field[0]]
        if ([string]::IsNullOrWhiteSpace($value) -or $value.Trim().Length -gt [int]$field[1] -or $value -match '[\x00-\x1f]') {
            throw 'Revise el nombre del negocio y los datos del Administrador.'
        }
    }
    if ([string]$Request.Identification -match '[\x00-\x1f]' -or ([string]$Request.Identification).Length -gt 30) {
        throw 'El documento del negocio admite hasta 30 caracteres.'
    }
    if ([string]$Request.AdminPassword -cnotmatch '^[0-9]{4}$' -or
        [string]$Request.AdminPassword -cne [string]$Request.AdminPasswordConfirmation) {
        throw 'La contraseña del Administrador debe tener cuatro números y coincidir con su confirmación.'
    }
    Assert-ControlPlusExistingPostgreSqlPassword ([string]$Request.PostgresPassword)
    if ($Request.ConfigureBackupsLater -isnot [bool]) { throw 'La opción de configurar respaldos después no es válida.' }
    if (([string]$Request.BackupPassphrase).Length -lt 12 -or [string]$Request.BackupPassphrase -match '[\x00-\x1f]' -or
        [string]$Request.BackupPassphrase -cne [string]$Request.BackupPassphraseConfirmation) {
        throw 'La contraseña de cifrado debe tener al menos doce caracteres y coincidir con su confirmación.'
    }
    if (-not $Request.ConfigureBackupsLater) {
        foreach ($key in @('LocalBackupPath','ExternalBackupPath')) {
            if ([string]::IsNullOrWhiteSpace([string]$Request[$key]) -or ([string]$Request[$key]).Length -gt 400) {
                throw 'Seleccione las dos carpetas de respaldo o elija configurarlas después.'
            }
            $null = Assert-ControlPlusInstallerPlainPath ([string]$Request[$key])
        }
        if ([IO.Path]::GetFullPath([string]$Request.LocalBackupPath).TrimEnd('\') -ieq
            [IO.Path]::GetFullPath([string]$Request.ExternalBackupPath).TrimEnd('\')) {
            throw 'La copia local y la externa deben usar carpetas distintas.'
        }
    }
}

function Read-ControlPlusInstallerManifest {
    param([string]$PackageDirectory)
    $package = Assert-ControlPlusInstallerPlainPath $PackageDirectory
    $manifestPath = Join-Path $package 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'El paquete no contiene manifest.json.' }
    try { $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
    catch { throw 'El manifiesto del paquete no es válido.' }
    if ($manifest.schemaVersion -ne 1 -or $manifest.runtimeIdentifier -cne 'win-x64' -or
        [string]$manifest.sourceCommit -cnotmatch '^[a-fA-F0-9]{40}$') { throw 'El paquete no tiene un formato de instalación compatible.' }
    if ($manifest.productVersion -isnot [string] -or -not (Test-ControlPlusProductVersion $manifest.productVersion)) {
        throw 'El paquete no identifica una versión semántica válida de ControlPlus.'
    }
    $migrations = @($manifest.expectedMigrations)
    if ($migrations.Count -eq 0 -or $migrations[-1] -cne $manifest.lastMigration) { throw 'El historial esperado del paquete no es válido.' }
    $previous = ''; $seenMigrations = @{}
    foreach ($id in $migrations) {
        if ([string]$id -cnotmatch '^\d{14}_[A-Za-z0-9_]+$' -or $seenMigrations.ContainsKey([string]$id) -or
            ($previous -and [string]::CompareOrdinal($previous, [string]$id) -ge 0)) { throw 'El historial esperado no es una secuencia única y ascendente.' }
        $seenMigrations[[string]$id] = $true; $previous = [string]$id
    }
    $seen = @{}
    foreach ($entry in @($manifest.files)) {
        $relative = [string]$entry.path
        if ([string]::IsNullOrWhiteSpace($relative) -or $relative -match '(^/|\\|:|(^|/)\.\.?(/|$)|[\x00-\x1f])' -or
            [string]$entry.sha256 -cnotmatch '^[a-fA-F0-9]{64}$' -or $seen.ContainsKey($relative)) { throw 'El inventario del paquete contiene rutas o huellas no válidas.' }
        $target = Assert-ControlPlusInstallerPlainPath (Join-Path $package $relative.Replace('/', '\'))
        if (-not $target.StartsWith($package + '\', [StringComparison]::OrdinalIgnoreCase) -or
            -not (Test-Path -LiteralPath $target -PathType Leaf)) { throw 'Falta un archivo del paquete de instalación.' }
        if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine [string]$entry.sha256) {
            throw 'Un archivo del paquete no coincide con su huella. Descargue nuevamente el ZIP completo.'
        }
        $seen[$relative] = $true
    }
    foreach ($required in @('api/ControlPlus.Api.exe','Install-ControlPlus.Core.ps1','Install-ControlPlus.Worker.ps1','Install-ControlPlus.PublishedService.ps1',
        'Install-ControlPlus.PostgreSql.ps1','Set-ControlPlusBrowser.ps1','dependencies/postgresql-18.7-2-windows-x64.exe','VERSION.txt')) {
        if (-not $seen.ContainsKey($required)) { throw 'El paquete está incompleto.' }
    }
    $versionLines = @(Get-Content -LiteralPath (Join-Path $package 'VERSION.txt') -Encoding UTF8)
    if (($versionLines -join "`n") -cne ("ControlPlus " + $manifest.productVersion + "`nCommit: " + $manifest.sourceCommit)) {
        throw 'La identificación del producto no coincide con el manifiesto del paquete.'
    }
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $package 'api') -Recurse -File -Force) {
        $relative = $file.FullName.Substring($package.Length + 1).Replace('\', '/')
        if (-not $seen.ContainsKey($relative)) { throw 'La carpeta de la API contiene archivos fuera del inventario.' }
        $null = Assert-ControlPlusInstallerPlainPath $file.FullName
    }
    return $manifest
}

function Invoke-ControlPlusInstallerPgProcess {
    param([string]$FilePath, [string[]]$Arguments, [string]$Password,
        [AllowEmptyString()][string]$InputText = '', [int]$TimeoutSeconds = 180,
        [string]$FailureMessage = 'No se pudo completar la operación con PostgreSQL.')
    # libpq en Windows puede convertir PGPASSWORD a la página de códigos local. El archivo UTF-8
    # conserva claves existentes con tildes y símbolos; nunca se transportan como argumentos.
    $privateRoot = Join-Path ([IO.Path]::GetTempPath()) ('ControlPlus-PgPass-' + [guid]::NewGuid().ToString('N'))
    $passFile = Join-Path $privateRoot 'pgpass.conf'
    try {
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true,$false)
        $currentSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        foreach ($sidText in @('S-1-5-18','S-1-5-32-544',$currentSid) | Select-Object -Unique) {
            $sid = New-Object Security.Principal.SecurityIdentifier($sidText)
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow')))
        }
        [void][IO.Directory]::CreateDirectory($privateRoot,$acl)
        $environment = @{ PGCLIENTENCODING='UTF8'; PGCONNECT_TIMEOUT='5' }
        if ($Password -match '[\r\n]') { $environment.PGPASSWORD = $Password }
        else {
            $escaped = $Password.Replace('\','\\').Replace(':','\:')
            [IO.File]::WriteAllText($passFile, ('*:*:*:*:' + $escaped + "`n"), [Text.UTF8Encoding]::new($false))
            $environment.PGPASSFILE = $passFile
        }
        return Invoke-ControlPlusInstallerProcess -FilePath $FilePath -Arguments $Arguments -Environment $environment `
            -InputText $InputText -TimeoutSeconds $TimeoutSeconds -FailureMessage $FailureMessage
    }
    finally {
        $Password = $null; $escaped = $null; $environment = $null
        if (Test-Path -LiteralPath $passFile) { Remove-Item -LiteralPath $passFile -Force }
        if ((Test-Path -LiteralPath $privateRoot) -and (Split-Path -Leaf $privateRoot) -cmatch '^ControlPlus-PgPass-[a-f0-9]{32}$' -and
            (Split-Path -Parent $privateRoot).TrimEnd('\') -ieq ([IO.Path]::GetTempPath().TrimEnd('\'))) {
            Remove-Item -LiteralPath $privateRoot -Force
        }
    }
}

function Invoke-ControlPlusInstallerSql {
    param([hashtable]$Context, [string]$Database, [string]$Sql, [string]$Password,
        [string]$FailureMessage = 'No se pudo completar la preparación de PostgreSQL.', [int]$TimeoutSeconds = 180)
    $arguments = @('-X','-w','-h','127.0.0.1','-p',[string]$Context.PgPort,'-U','postgres','-d',$Database,
        '-v','ON_ERROR_STOP=1','-A','-t','-q','-f','-')
    return Invoke-ControlPlusInstallerPgProcess -FilePath (Join-Path $Context.PgBinDirectory 'psql.exe') -Arguments $arguments `
        -Password $Password -InputText $Sql -FailureMessage $FailureMessage -TimeoutSeconds $TimeoutSeconds
}

function Invoke-ControlPlusInstallerApi {
    param([string]$Url,[string]$Method,[string]$Path,$Body,[hashtable]$Headers = @{})
    $parameters = @{ Uri = $Url + $Path; Method = $Method; Headers = $Headers; UseBasicParsing = $true; TimeoutSec = 30; ErrorAction = 'Stop' }
    if ($null -ne $Body) {
        $parameters.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 8 -Compress))
        $parameters.ContentType = 'application/json; charset=utf-8'
    }
    try { return Invoke-RestMethod @parameters }
    catch { throw 'La API no pudo completar la configuración inicial. Revise la instalación antes de volver a intentar.' }
}

function Wait-ControlPlusInstallerHealth {
    param([string]$Url, [int]$TimeoutSeconds = 90)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        try {
            $health = Invoke-RestMethod -Uri ($Url + '/api/health') -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
            $database = Invoke-RestMethod -Uri ($Url + '/api/health/database') -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
            if ($health.status -eq 'healthy' -and $database.status -eq 'healthy') { return }
        } catch { }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'El servicio no confirmó la salud de la aplicación y de la base de datos.'
}

function Invoke-ControlPlusInstallation {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Request,
        [Parameter(Mandatory = $true)][string]$PackageDirectory, [hashtable]$TestContext)
    $ErrorActionPreference = 'Stop'
    $changed = $false; $mutex = $null; $locked = $false; $apiProcess = $null
    $configuration = $null; $environment = $null; $appPassword = $null; $backupPassword = $null; $token = $null
    try {
        Write-ControlPlusInstallerProgress 'validation' 'Comprobando los datos y el paquete.' 3
        Assert-ControlPlusInstallerRequest $Request
        $manifest = Read-ControlPlusInstallerManifest $PackageDirectory
        $package = Assert-ControlPlusInstallerPlainPath $PackageDirectory
        $testMode = $null -ne $TestContext
        $context = @{ PgBinDirectory = 'C:\Program Files\PostgreSQL\18\bin'; PgPort = 5432; DatabaseName = 'controlplus';
            InstallDirectory = (Join-Path $env:ProgramFiles 'ControlPlus\api'); DataDirectory = (Join-Path $env:ProgramData 'ControlPlus'); ApiPort = 5000 }
        if ($testMode) {
            foreach ($key in @('PgBinDirectory','DatabaseName','InstallDirectory','DataDirectory','ApiPort','SkipWindowsService')) {
                if (-not $TestContext.ContainsKey($key)) { throw 'Falta configuración obligatoria del entorno de prueba aislado.' }
            }
            $port = $TestContext.PgPort
            if (-not $port -and $TestContext.ContainsKey('Port')) { $port = $TestContext.Port }
            if ($TestContext.SkipWindowsService -isnot [bool] -or -not $TestContext.SkipWindowsService -or
                [string]$TestContext.DatabaseName -cnotmatch '^controlplus_test_[a-f0-9]{32}$' -or
                [int]$port -lt 1024 -or [int]$port -gt 65535 -or [int]$port -eq 5432 -or
                [int]$TestContext.ApiPort -lt 1024 -or [int]$TestContext.ApiPort -gt 65535 -or [int]$TestContext.ApiPort -eq 5000 -or
                [int]$TestContext.ApiPort -eq [int]$port) { throw 'El entorno de prueba debe usar una base temporal y puertos aislados.' }
            $context.PgPort = [int]$port; $context.ApiPort = [int]$TestContext.ApiPort; $context.DatabaseName = [string]$TestContext.DatabaseName
            $context.PgBinDirectory = Assert-ControlPlusInstallerPlainPath ([string]$TestContext.PgBinDirectory)
            $context.InstallDirectory = Assert-ControlPlusInstallerTempPath ([string]$TestContext.InstallDirectory)
            $context.DataDirectory = Assert-ControlPlusInstallerTempPath ([string]$TestContext.DataDirectory)
        }
        else {
            if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'El paquete requiere Windows y PowerShell de 64 bits. Abra Instalar.cmd.' }
            $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
            $principal = New-Object Security.Principal.WindowsPrincipal($identity)
            try { $administrator = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
            finally { $identity.Dispose() }
            if (-not $administrator) { throw 'Ejecute el instalador como Administrador de Windows.' }
            if (Get-Service -Name 'ControlPlus' -ErrorAction SilentlyContinue) { throw 'Ya existe el servicio ControlPlus. Este instalador solo admite instalaciones nuevas.' }
            . (Join-Path $package 'Install-ControlPlus.PostgreSql.ps1')
            . (Join-Path $package 'Set-ControlPlusBrowser.ps1')
            $null = Get-ControlPlusEdgePath
            $context.InstallDirectory = Assert-ControlPlusInstallerPlainPath $context.InstallDirectory
            $context.DataDirectory = Assert-ControlPlusInstallerPlainPath $context.DataDirectory
        }
        if (Test-Path -LiteralPath $context.InstallDirectory) { throw 'Ya existen archivos de ControlPlus en el destino. No se sobrescribió la instalación.' }
        if (Test-Path -LiteralPath $context.DataDirectory) { throw 'Ya existe configuración o evidencia de ControlPlus en este equipo. No se sobrescribió.' }
        if ($context.InstallDirectory -ieq $context.DataDirectory -or $context.InstallDirectory.StartsWith($context.DataDirectory + '\', [StringComparison]::OrdinalIgnoreCase) -or
            $context.DataDirectory.StartsWith($context.InstallDirectory + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Los directorios de publicación y configuración deben ser independientes.' }
        if (Get-NetTCPConnection -LocalPort $context.ApiPort -State Listen -ErrorAction SilentlyContinue) { throw 'El puerto de la aplicación ya está ocupado. Cierre la otra instancia antes de instalar.' }
        $mutex = New-Object Threading.Mutex($false, ('Global\ControlPlusNewInstallation-' + $context.PgPort))
        try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Ya hay otro instalador preparando este PostgreSQL.' }
        if (-not $testMode) {
            $postgresPlan = Get-ControlPlusPostgreSqlPlan
            if ($postgresPlan -eq 'Install') {
                Assert-ControlPlusPostgreSqlPassword ([string]$Request.PostgresPassword) ([string]$Request.PostgresPasswordConfirmation)
                Write-ControlPlusInstallerProgress 'dependencies' 'Instalando PostgreSQL 18 y sus herramientas automáticamente. Puede tardar varios minutos.' 7
                Install-ControlPlusPostgreSqlDependency -PackageDirectory $package -Dependency $manifest.postgreSql -Password ([string]$Request.PostgresPassword) -Confirmation ([string]$Request.PostgresPasswordConfirmation)
            }
        }
        foreach ($name in @('psql.exe','pg_dump.exe','pg_restore.exe')) {
            if (-not (Test-Path -LiteralPath (Join-Path $context.PgBinDirectory $name) -PathType Leaf)) { throw 'Faltan las herramientas de PostgreSQL 18.' }
        }
        $version = Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $context.PgBinDirectory 'psql.exe') -Arguments @('--version')
        if ($version -notmatch 'PostgreSQL\) 18\.') { throw 'Las herramientas de PostgreSQL deben ser de la versión 18.' }
        Write-ControlPlusInstallerProgress 'preflight' 'Comprobando que el destino esté vacío.' 12
        $preflight = Invoke-ControlPlusInstallerSql $context 'postgres' @"
SELECT current_setting('server_version_num');
SHOW data_directory;
SHOW is_superuser;
SELECT count(*) FROM pg_database WHERE datname = '$($context.DatabaseName)';
SELECT count(*) FROM pg_roles WHERE rolname IN ('controlplus_app', 'controlplus_backup');
"@ ([string]$Request.PostgresPassword) 'No se pudo comprobar PostgreSQL. Revise su contraseña y el servicio local.'
        $rows = @($preflight -split '\r?\n' | Where-Object { $_.Trim() -ne '' })
        if ($rows.Count -ne 5 -or [int]$rows[0] -lt 180000 -or [int]$rows[0] -ge 190000) { throw 'El servidor conectado debe ser PostgreSQL 18.' }
        if ($testMode) { $null = Assert-ControlPlusInstallerTempPath $rows[1].Trim() }
        if ($rows[2] -cne 'on') { throw 'POSTGRES_ADMIN_REQUIRED' }
        if ([int]$rows[3] -ne 0) { throw 'La base de datos ya existe. Este instalador no reemplaza ni modifica bases existentes.' }
        if ([int]$rows[4] -ne 0) { throw 'Ya existen roles de ControlPlus en PostgreSQL. No se cambiaron sus contraseñas ni permisos.' }
        $databaseDrive = [IO.Path]::GetPathRoot($rows[1].Trim())
        if (-not $Request.ConfigureBackupsLater -and [IO.Path]::GetPathRoot([string]$Request.LocalBackupPath).TrimEnd('\') -ieq $databaseDrive.TrimEnd('\')) {
            throw 'Seleccione para la copia local un disco distinto al de PostgreSQL o configure los respaldos después.'
        }
        $appPassword = New-ControlPlusInstallerSecret 36; $backupPassword = New-ControlPlusInstallerSecret 36
        $jwt = New-ControlPlusInstallerSecret 64; $master = New-ControlPlusInstallerSecret 48
        $changed = $true
        Write-ControlPlusInstallerProgress 'database' 'Creando los roles limitados y la base nueva.' 22
        $null = Invoke-ControlPlusInstallerSql $context 'postgres' @"
BEGIN;
CREATE ROLE controlplus_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION PASSWORD '$appPassword';
CREATE ROLE controlplus_backup LOGIN NOSUPERUSER CREATEDB NOCREATEROLE NOREPLICATION PASSWORD '$backupPassword';
GRANT pg_read_all_data TO controlplus_backup;
COMMIT;
CREATE DATABASE $($context.DatabaseName) OWNER controlplus_app;
GRANT CONNECT ON DATABASE $($context.DatabaseName) TO controlplus_backup;
"@ ([string]$Request.PostgresPassword) 'No se pudo crear la base nueva. Se conservó cualquier preparación parcial para revisión técnica.'
        $appConnection = "Host=127.0.0.1;Port=$($context.PgPort);Database=$($context.DatabaseName);Username=controlplus_app;Password=$appPassword"
        $backupConnection = "Host=127.0.0.1;Port=$($context.PgPort);Database=$($context.DatabaseName);Username=controlplus_backup;Password=$backupPassword"
        $apiSource = Join-Path $package 'api'
        Write-ControlPlusInstallerProgress 'migrations' 'Preparando el esquema de la base nueva.' 35
        $null = Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $apiSource 'ControlPlus.Api.exe') `
            -Arguments @('--migrate-to',[string]$manifest.lastMigration) -WorkingDirectory $apiSource -TimeoutSeconds 600 `
            -Environment @{ ConnectionStrings__ControlPlusDb = $appConnection; CONTROLPLUS_MIGRATIONS_ENABLED = 'true'; ASPNETCORE_ENVIRONMENT = 'Production'; DOTNET_ENVIRONMENT = 'Production' } `
            -FailureMessage 'No se pudo completar el esquema de la base nueva. La instalación quedó incompleta y requiere revisión técnica.'
        $history = Invoke-ControlPlusInstallerSql $context $context.DatabaseName 'SELECT "MigrationId" FROM public."__EFMigrationsHistory" ORDER BY "MigrationId";' ([string]$Request.PostgresPassword)
        $applied = @($history -split '\r?\n' | Where-Object { $_.Trim() -ne '' })
        if ($applied.Count -ne @($manifest.expectedMigrations).Count) { throw 'El historial creado no coincide con el paquete. La instalación quedó incompleta.' }
        for ($index = 0; $index -lt $applied.Count; $index++) {
            if ($applied[$index] -cne $manifest.expectedMigrations[$index]) { throw 'El historial creado no coincide exactamente con el paquete.' }
        }
        $null = Invoke-ControlPlusInstallerSql $context $context.DatabaseName @'
GRANT SELECT, INSERT, UPDATE ON configuracion.destino_respaldo, configuracion.ejecucion_respaldo,
configuracion.copia_respaldo, configuracion.prueba_restauracion TO controlplus_app;
'@ ([string]$Request.PostgresPassword)
        $configuration = @{
            ConnectionStrings = @{ ControlPlusDb = $appConnection; ControlPlusBackup = $backupConnection }
            Jwt = @{ SigningKey = $jwt }
            Installation = @{ MasterKey = $master }
            Backup = @{ Enabled = $true; EncryptionPassphrase = [string]$Request.BackupPassphrase; DatabaseDriveRoot = $databaseDrive; PgBinDirectory = $context.PgBinDirectory }
            Urls = "http://localhost:$($context.ApiPort)"
        }
        Write-ControlPlusInstallerProgress 'service' 'Instalando la aplicación y su servicio.' 55
        if ($testMode) {
            $null = New-Item -ItemType Directory -Path $context.InstallDirectory -Force
            Copy-Item -Path (Join-Path $apiSource '*') -Destination $context.InstallDirectory -Recurse -Force
            $environment = @{ ASPNETCORE_ENVIRONMENT = 'Production'; DOTNET_ENVIRONMENT = 'Production';
                ASPNETCORE_URLS = $configuration.Urls; ConnectionStrings__ControlPlusDb = $appConnection; ConnectionStrings__ControlPlusBackup = $backupConnection;
                Jwt__SigningKey = $jwt; Installation__MasterKey = $master; Security__AllowIsolatedTestDatabase = 'true'; Security__CredentialFormat = 'PIN4';
                Backup__Enabled = ([string]$configuration.Backup.Enabled).ToLowerInvariant(); Backup__DatabaseDriveRoot = $databaseDrive; Backup__PgBinDirectory = $context.PgBinDirectory;
                Backup__StagingDirectory = (Join-Path $context.DataDirectory 'respaldos-trabajo') }
            $environment.Backup__EncryptionPassphrase = [string]$Request.BackupPassphrase
            $apiProcess = New-ControlPlusInstallerProcess -FilePath (Join-Path $context.InstallDirectory 'ControlPlus.Api.exe') -Arguments @() -Environment $environment -WorkingDirectory $context.InstallDirectory
            if (-not $apiProcess.Start()) { throw 'No se pudo iniciar la API de prueba.' }
            $apiProcess.StandardInput.Close()
            $script:ControlPlusInstallerTestApiProcess = $apiProcess; $TestContext.TestApiProcess = $apiProcess
            $TestContext.TestApiOutput = $apiProcess.StandardOutput.ReadToEndAsync(); $TestContext.TestApiError = $apiProcess.StandardError.ReadToEndAsync()
            $url = $configuration.Urls
        }
        else {
            $null = New-Item -ItemType Directory -Path $context.DataDirectory
            $null = Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $env:WINDIR 'System32\icacls.exe') `
                -Arguments @($context.DataDirectory,'/inheritance:r','/grant:r','*S-1-5-18:(OI)(CI)F','*S-1-5-32-544:(OI)(CI)F') `
                -FailureMessage 'No se pudieron proteger los archivos de configuración.'
            $configurationPath = Join-Path $context.DataDirectory 'api-secrets.json'
            [IO.File]::WriteAllText($configurationPath, ($configuration | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
            $null = Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $env:WINDIR 'System32\icacls.exe') `
                -Arguments @($configurationPath,'/inheritance:r','/grant:r','*S-1-5-18:F','*S-1-5-32-544:F') `
                -FailureMessage 'No se pudieron restringir los permisos del archivo privado.'
            . (Join-Path $package 'Install-ControlPlus.PublishedService.ps1')
            $activationCredential=[pscredential]::new('postgres',(ConvertTo-SecureString ([string]$Request.PostgresPassword) -AsPlainText -Force))
            & (Join-Path $apiSource 'recovery\Enable-RegisteredRecovery.ps1') -PostgresCredential $activationCredential | Out-Null
            $url = Install-ControlPlusPublishedService -SourceDirectory $apiSource -InstallDirectory $context.InstallDirectory -ConfigurationPath $configurationPath
            if ($url -cne 'http://localhost:5000') { throw 'El servicio no confirmó la dirección local esperada.' }
        }
        Wait-ControlPlusInstallerHealth $url
        Write-ControlPlusInstallerProgress 'bootstrap' 'Configurando el negocio y el Administrador.' 72
        $identification = ([string]$Request.Identification).Trim()
        if (-not $identification) { $identification = $null }
        $null = Invoke-ControlPlusInstallerApi $url 'POST' '/api/auth/setup' @{
            establishmentName = ([string]$Request.EstablishmentName).Trim(); establishmentIdentification = $identification
            installationCode = 'PRINCIPAL'; installationSerial = '001'; terminalCode = 'CAJA-01'; terminalName = 'Caja principal'
            userName = ([string]$Request.AdminUserName).Trim(); displayName = ([string]$Request.AdminDisplayName).Trim(); password = [string]$Request.AdminPassword
        } @{ 'X-ControlPlus-Master-Key' = $master }
        $login = Invoke-ControlPlusInstallerApi $url 'POST' '/api/auth/login' @{ userName = ([string]$Request.AdminUserName).Trim(); password = [string]$Request.AdminPassword }
        $token = [string]$login.accessToken
        if (-not $token -or $login.passwordChangeRequired) { throw 'No se confirmó el acceso del Administrador nuevo.' }
        $authorization = @{ Authorization = 'Bearer ' + $token }
        $null = Invoke-ControlPlusInstallerApi $url 'POST' '/api/cash/register' @{ code = 'CAJA-01'; name = 'Caja principal' } $authorization
        $cash = Invoke-ControlPlusInstallerApi $url 'GET' '/api/cash/state' $null $authorization
        if (-not $cash.isConfigured) { throw 'La caja inicial no quedó configurada.' }
        if (-not $Request.ConfigureBackupsLater) {
            Write-ControlPlusInstallerProgress 'backups' 'Configurando los destinos de respaldo.' 88
            foreach ($destination in @(@('LOCAL_FISICO_SEPARADO','LocalBackupPath'), @('EXTERNO_CIFRADO','ExternalBackupPath'))) {
                $null = Invoke-ControlPlusInstallerApi $url 'PUT' ('/api/backups/destinations/' + $destination[0]) `
                    @{ path = [string]$Request[$destination[1]]; active = $true; expectedVersion = $null } $authorization
            }
        }
        Wait-ControlPlusInstallerHealth $url 20
        if (-not $testMode -and (Get-Service -Name 'ControlPlus' -ErrorAction Stop).Status -ne 'Running') { throw 'El servicio no quedó en ejecución.' }
        Write-ControlPlusInstallerProgress 'finished' 'Instalación nueva y acceso inicial comprobados.' 100
        return [pscustomobject]@{ Message = 'CONTROLPLUS_INSTALLATION_OK'; Url = $url; DatabaseName = $context.DatabaseName;
            TestApiProcess = $apiProcess; ApiProcess = $apiProcess; ApiProcessId = $(if ($apiProcess) { $apiProcess.Id } else { $null }) }
    }
    catch {
        if ($changed) { throw 'La instalación nueva quedó incompleta. No se borraron bases ni roles. Conserve el equipo para revisión técnica antes de reintentar.' }
        # Solo propagar mensajes de nuestras validaciones; nunca texto de procesos, proveedores o respuestas HTTP.
        $safe = [string]$_.Exception.Message
        if ($safe -notmatch '^(Falt|Revise|El |La |Los |Las |Un |Una |No |Ya |Seleccione|Escriba|Ejecute|Instale|Se |Este |Los|Conserve)') {
            $safe = 'No se pudo iniciar la instalación. Revise los datos y los requisitos del equipo.'
        }
        throw $safe
    }
    finally {
        if ($locked -and $mutex) { try { $mutex.ReleaseMutex() } catch { } }
        if ($mutex) { $mutex.Dispose() }
        $configuration = $null; $environment = $null; $appPassword = $null; $backupPassword = $null; $jwt = $null; $master = $null; $token = $null
    }
}
