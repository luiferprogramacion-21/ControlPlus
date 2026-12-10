#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$PackageDirectory,
    [ValidateSet('install','check-postgres')][string]$Operation = 'install')

$ErrorActionPreference = 'Stop'
$Operation = $Operation.ToLowerInvariant()
[Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$request = $null; $json = $null
try {
    . (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')
    # La GUI cierra stdin después de escribir una sola solicitud. Nunca usar argumentos para contraseñas.
    $json = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($json) -or $json.Length -gt 32768) { throw 'La solicitud de instalación no es válida.' }
    try { $inputObject = $json | ConvertFrom-Json -ErrorAction Stop }
    catch { throw 'La solicitud de instalación no es válida.' }
    $allowed = @('EstablishmentName','Identification','AdminUserName','AdminDisplayName','AdminPassword','AdminPasswordConfirmation',
        'PostgresPassword','PostgresPasswordConfirmation','BackupPassphrase','BackupPassphraseConfirmation','LocalBackupPath','ExternalBackupPath','ConfigureBackupsLater')
    if ($Operation -ceq 'check-postgres') { $allowed = @('PostgresPassword') }
    if ($null -eq $inputObject -or $inputObject -is [array] -or $inputObject -is [string]) { throw 'La solicitud de instalación no es válida.' }
    $request = @{}
    foreach ($property in $inputObject.PSObject.Properties) {
        if ($allowed -cnotcontains $property.Name) { throw 'La solicitud contiene una opción no permitida.' }
        if ($property.Name -ne 'ConfigureBackupsLater' -and $null -ne $property.Value -and $property.Value -isnot [string]) {
            throw 'La solicitud contiene un dato no válido.'
        }
        $request[$property.Name] = $property.Value
    }
    $json = $null; $inputObject = $null
    if ($Operation -ceq 'check-postgres') {
        if (-not $request.ContainsKey('PostgresPassword')) { throw 'POSTGRES_PASSWORD_REQUIRED' }
        Assert-ControlPlusExistingPostgreSqlPassword ([string]$request.PostgresPassword)
        try { $null = Read-ControlPlusInstallerManifest $PackageDirectory }
        catch { throw 'POSTGRES_PACKAGE_INVALID' }
        . (Join-Path $PSScriptRoot 'Install-ControlPlus.PostgreSql.ps1')
        $result = Test-ControlPlusPostgreSqlConnection -Password ([string]$request.PostgresPassword)
        [Console]::Out.WriteLine((@{ type = 'postgres-checked'; code = $result.Code; message = $result.Message;
            serverMajorVersion = $result.ServerMajorVersion } | ConvertTo-Json -Compress))
        exit 0
    }
    $result = Invoke-ControlPlusInstallation -Request $request -PackageDirectory $PackageDirectory
    [Console]::Out.WriteLine((@{ type = 'completed'; message = 'CONTROLPLUS_INSTALLATION_OK'; url = $result.Url } | ConvertTo-Json -Compress))
    exit 0
}
catch {
    # No devolver Exception.Message: un error de PowerShell o una herramienta puede contener datos del formulario.
    $postgresFailure = Get-ControlPlusPostgreSqlCheckFailure ([string]$_.Exception.Message)
    if ($postgresFailure) {
        [Console]::Out.WriteLine((@{ type = 'error'; code = $postgresFailure.code; message = $postgresFailure.message } | ConvertTo-Json -Compress))
        exit 1
    }
    if ($Operation -ceq 'check-postgres') {
        $postgresFailure = Get-ControlPlusPostgreSqlCheckFailure 'POSTGRES_CHECK_REQUEST_INVALID'
        [Console]::Out.WriteLine((@{ type = 'error'; code = $postgresFailure.code; message = $postgresFailure.message } | ConvertTo-Json -Compress))
        exit 1
    }
    $message = 'No se pudo completar la instalación. Revise los requisitos y los datos. Si se inició la preparación, no borre bases ni roles y solicite revisión técnica.'
    $knownMessages = @(
        'El paquete requiere Windows y PowerShell de 64 bits. Abra Instalar.cmd.',
        'No terminó la instalación automática de PostgreSQL. Se conservaron sus archivos para revisión.',
        'PostgreSQL 18 ya existe, pero su servicio está detenido. Solicite revisión antes de instalar.',
        'El puerto 5432 está ocupado. No se instalará ni modificará PostgreSQL en este equipo.',
        'Este equipo tiene otra instalación de PostgreSQL. Solicite revisión antes de instalar ControlPlus.',
        'Hay archivos o registro de PostgreSQL 18 de una preparación anterior. Se conservaron; solicite revisión.',
        'La contraseña nueva de PostgreSQL debe coincidir, tener al menos 12 caracteres, mayúscula, minúscula y número. Puede usar ! @ % _ + . -',
        'No se pudo validar la firma del instalador oficial de PostgreSQL.',
        'La base de datos ya existe. Este instalador no reemplaza ni modifica bases existentes.',
        'Ya existen roles de ControlPlus en PostgreSQL. No se cambiaron sus contraseñas ni permisos.',
        'Ya existe el servicio ControlPlus. Este instalador solo admite instalaciones nuevas.',
        'Ya existen archivos de ControlPlus en el destino. No se sobrescribió la instalación.',
        'Ya existe configuración o evidencia de ControlPlus en este equipo. No se sobrescribió.',
        'Instale PostgreSQL 18 e inicie su servicio antes de continuar.',
        'No se pudo comprobar PostgreSQL. Revise su contraseña y el servicio local.',
        'El puerto de la aplicación ya está ocupado. Cierre la otra instancia antes de instalar.',
        'Un archivo del paquete no coincide con su huella. Descargue nuevamente el ZIP completo.',
        'Seleccione para la copia local un disco distinto al de PostgreSQL o configure los respaldos después.',
        'La instalación nueva quedó incompleta. No se borraron bases ni roles. Conserve el equipo para revisión técnica antes de reintentar.'
    )
    if ($knownMessages -ccontains [string]$_.Exception.Message) { $message = [string]$_.Exception.Message }
    if ([string]$_.Exception.Message -ceq 'La base de datos ya existe. Este instalador no reemplaza ni modifica bases existentes.') {
        $message = 'Ya existe una base de ControlPlus. Este instalador no la reemplaza.'
    }
    if ([string]$_.Exception.Message -ceq 'No se pudo comprobar PostgreSQL. Revise su contraseña y el servicio local.') {
        $message = 'No se pudo conectar a PostgreSQL. Revisa su contraseña y que el servicio esté iniciado.'
    }
    if ($request) {
        try { Assert-ControlPlusInstallerRequest $request }
        catch { $message = 'Revise los datos del negocio, las contraseñas y las carpetas de respaldo del formulario.' }
    }
    [Console]::Out.WriteLine((@{ type = 'error'; message = $message } | ConvertTo-Json -Compress))
    exit 1
}
finally {
    if ($request) { foreach ($key in @($request.Keys)) { $request[$key] = $null } }
    $request = $null; $json = $null; $inputObject = $null; $result = $null
}
