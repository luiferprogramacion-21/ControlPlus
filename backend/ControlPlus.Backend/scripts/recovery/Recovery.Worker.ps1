#requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('prepare','apply','discard')][string]$Operation='prepare',[string]$PackageDirectory='')
$ErrorActionPreference='Stop'
[Console]::InputEncoding=New-Object Text.UTF8Encoding($false)
[Console]::OutputEncoding=New-Object Text.UTF8Encoding($false)
$request=$null;$json=$null
try {
    . (Join-Path $PSScriptRoot 'Recovery.Core.ps1')
    $json=[Console]::In.ReadToEnd()
    if([string]::IsNullOrWhiteSpace($json) -or $json.Length -gt 32768){throw 'RECOVERY_REQUEST_INVALID'}
    $object=$json|ConvertFrom-Json -ErrorAction Stop
    if($object -isnot [pscustomobject]){throw 'RECOVERY_REQUEST_INVALID'}
    $allowed=if($Operation -eq 'prepare'){@('BackupFile','BackupPassphrase','PostgresPassword','PostgresPasswordConfirmation','OriginalConfigurationPath')}else{@('ReceiptId','PostgresPassword','Confirmation')}
    $request=@{}
    foreach($property in $object.PSObject.Properties) {
        if($allowed -cnotcontains $property.Name -or ($null -ne $property.Value -and $property.Value -isnot [string])){throw 'RECOVERY_REQUEST_INVALID'}
        $request[$property.Name]=$property.Value
    }
    $json=$null;$object=$null
    if($Operation -eq 'prepare'){$result=Prepare-ControlPlusRecovery $request $PackageDirectory; $result.type='prepared'}
    elseif($Operation -eq 'apply'){$result=Complete-ControlPlusRecovery $request $PackageDirectory; $result.type='completed'}
    else{$result=Discard-ControlPlusRecovery $request $PackageDirectory;$result.type='completed'}
    [Console]::Out.WriteLine(($result|ConvertTo-Json -Depth 5 -Compress))
    exit 0
}
catch {
    $code=[string]$_.Exception.Message
    $messages=@{
        RECOVERY_WINDOWS_ADMIN_REQUIRED='Abre Recuperar y acepta el permiso de Administrador de Windows.'
        RECOVERY_TOOLS_MISSING='Faltan archivos de recuperación. Extrae de nuevo todo el paquete y vuelve a abrir Recuperar.'
        RECOVERY_FULL_PACKAGE_REQUIRED='Para recuperar en otro equipo, utiliza el paquete completo de instalación de ControlPlus.'
        RECOVERY_VERSION_UNSUPPORTED='La versión instalada no incluye esta herramienta. Actualiza ControlPlus antes de recuperar.'
        RECOVERY_CONFIGURATION_INVALID='No se pudo validar la configuración privada. Selecciona el archivo original o solicita revisión de soporte.'
        RECOVERY_FUTURE_BACKUP_KEY_REQUIRED='Para una copia .dump en un equipo nuevo, escribe en Contraseña de esta copia la clave que usarás para los futuros respaldos y guárdala fuera del computador, o selecciona la configuración privada anterior.'
        RECOVERY_PREVIOUS_INSTALLATION='Hay una preparación anterior o datos de ControlPlus en este equipo. Conserva los archivos y solicita revisión.'
        RECOVERY_POSTGRES_VERSION_UNSUPPORTED='Se necesita PostgreSQL 18 para utilizar esta copia con ControlPlus.'
        RECOVERY_POSTGRES_ADMIN_REQUIRED='La cuenta postgres necesita permisos de administrador para crear la base restaurada.'
        RECOVERY_DATABASE_COMMAND_FAILED='No se pudo completar la conexión con PostgreSQL. Revisa la contraseña actual y que el servicio esté iniciado.'
        RECOVERY_BACKUP_INVALID='El archivo no es una copia válida de ControlPlus. Selecciona un archivo .dump o .dump.cpbk completo.'
        RECOVERY_BACKUP_KEY_OR_FORMAT_INVALID='No se pudo abrir la copia: revisa su contraseña de respaldo y comprueba que el archivo esté completo.'
        RECOVERY_BACKUP_RESTORE_FAILED='No se pudo restaurar la copia en la base separada. Los datos actuales se conservaron.'
        RECOVERY_HISTORY_MISMATCH='La estructura de la copia no coincide con esta versión. Utiliza una copia compatible o solicita soporte.'
        RECOVERY_BACKUP_NOT_COMPATIBLE='La copia no contiene una única tienda válida o faltan permisos para utilizarla.'
        RECOVERY_ADMINISTRATOR_MISSING='La copia no contiene un Administrador activo. Solicita soporte para revisar el acceso.'
        RECOVERY_CANDIDATE_INVALID='La preparación de la copia no pudo verificarse. Los datos actuales se conservaron.'
        RECOVERY_CONFIRMATION_REQUIRED='Escribe RESTAURAR para confirmar la recuperación de los datos seleccionados.'
        RECOVERY_PREPARATION_CHANGED='La copia o su preparación cambió o venció. Descarta la preparación y vuelve a comprobar la copia.'
        RECOVERY_SAFETY_BACKUP_FAILED='No se pudo proteger la base actual. La recuperación se detuvo y se conservan sus datos.'
        RECOVERY_APPLY_FAILED_ROLLED_BACK='No terminó la recuperación. Se volvió a la base anterior y se conserva la copia preparada para revisión.'
        RECOVERY_ROLLBACK_FAILED='La recuperación requiere revisión de soporte. Se conservaron las bases y los archivos de seguridad.'
        RECOVERY_ANOTHER_OPERATION_RUNNING='Otra recuperación está en curso. Espera a que termine antes de continuar.'
    }
    if(-not $messages.ContainsKey($code)){$code='RECOVERY_FAILED';$message='No se pudo completar la recuperación. Conserva esta ventana y solicita soporte; no borres bases ni archivos.'}else{$message=$messages[$code]}
    [Console]::Out.WriteLine((@{type='error';code=$code;message=$message}|ConvertTo-Json -Compress))
    exit 1
}
finally {if($request){foreach($key in @($request.Keys)){$request[$key]=$null}};$request=$null;$json=$null;$result=$null}
