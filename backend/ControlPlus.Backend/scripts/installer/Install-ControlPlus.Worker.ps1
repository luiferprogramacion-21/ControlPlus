#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$PackageDirectory)

$ErrorActionPreference = 'Stop'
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
        'PostgresPassword','BackupPassphrase','BackupPassphraseConfirmation','LocalBackupPath','ExternalBackupPath','ConfigureBackupsLater')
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
    $result = Invoke-ControlPlusInstallation -Request $request -PackageDirectory $PackageDirectory
    [Console]::Out.WriteLine((@{ type = 'completed'; message = 'CONTROLPLUS_INSTALLATION_OK'; url = $result.Url } | ConvertTo-Json -Compress))
    exit 0
}
catch {
    # No devolver Exception.Message: un error de PowerShell o una herramienta puede contener datos del formulario.
    $message = 'No se pudo completar la instalación. Revise los requisitos y los datos. Si se inició la preparación, no borre bases ni roles y solicite revisión técnica.'
    $knownMessages = @(
        'El paquete requiere Windows y PowerShell de 64 bits. Abra Instalar.cmd.',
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
