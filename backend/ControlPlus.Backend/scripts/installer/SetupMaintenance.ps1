#requires -Version 5.1
function Register-ControlPlusApplication {
    $api=Join-Path $env:ProgramFiles 'ControlPlus\api'
    $uninstall=Join-Path $api 'Uninstall-ControlPlus.ps1'
    if (-not (Test-Path -LiteralPath $uninstall -PathType Leaf)) {throw 'Falta el desinstalador publicado.'}
    $version=(Get-Item -LiteralPath (Join-Path $api 'ControlPlus.Api.dll')).VersionInfo.ProductVersion
    $key='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ControlPlus'
    $shell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    New-Item -Path $key -Force -ErrorAction Stop | Out-Null
    $values=@{DisplayName='ControlPlus'; DisplayVersion=$version; Publisher='ControlPlus'; InstallLocation=$api
        DisplayIcon=(Join-Path $api 'wwwroot\controlplus.ico'); UninstallString=('"'+$shell+'" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "'+$uninstall+'"')}
    foreach ($name in $values.Keys) {New-ItemProperty -LiteralPath $key -Name $name -Value $values[$name] -PropertyType String -Force -ErrorAction Stop | Out-Null}
}

function Get-ControlPlusInstalledRelease([string]$Executable) {
    $info=Invoke-ControlPlusInstallerProcess -FilePath $Executable -Arguments @('--recovery-info') -WorkingDirectory (Split-Path -Parent $Executable) -TimeoutSeconds 30 -FailureMessage 'La versión instalada no permite comprobar su compatibilidad.'
    return ($info | ConvertFrom-Json)
}

function Enable-ControlPlusUpdatedRecovery([string]$PackageRoot,[string]$ConfigPath) {
    if ((Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json).ConnectionStrings.ControlPlusRecovery) {return}
    $credential=Get-Credential -UserName 'postgres' -Message 'Escribe la contraseña actual de PostgreSQL para preparar la recuperación dentro de ControlPlus.'
    if(!$credential){throw 'Se canceló la preparación de la recuperación.'}
    & (Join-Path $PackageRoot 'api\recovery\Enable-RegisteredRecovery.ps1') -PostgresCredential $credential | Out-Null
}

function Assert-ControlPlusInstalledHistory([string]$ConfigPath, [string[]]$Expected) {
    try {
        $connection=New-Object System.Data.Common.DbConnectionStringBuilder
        $connection.set_ConnectionString(([IO.File]::ReadAllText($ConfigPath) | ConvertFrom-Json).ConnectionStrings.ControlPlusBackup)
        if ($connection['Host'] -ne '127.0.0.1' -or $connection['Database'] -ne 'controlplus' -or $connection['Username'] -ne 'controlplus_backup') {throw 'config'}
        $port=if ($connection.ContainsKey('Port')) {[int]$connection['Port']} else {5432}
        $arguments=@('-X','-w','-h','127.0.0.1','-p',[string]$port,'-U','controlplus_backup','-d','controlplus','-v','ON_ERROR_STOP=1','-Atq','-f','-')
        $history=Invoke-ControlPlusInstallerPgProcess (Join-Path $env:ProgramFiles 'PostgreSQL\18\bin\psql.exe') $arguments ([string]$connection['Password']) 'SELECT "MigrationId" FROM public."__EFMigrationsHistory" ORDER BY "MigrationId";'
    } catch {throw 'No se pudo comprobar la base conservada. Revisa el servicio PostgreSQL y la configuración privada.'}
    if ((($history.Trim() -split '\r?\n') -join '|') -cne ($Expected -join '|')) {throw 'El historial de la base conservada requiere revisión antes de reinstalar.'}
}

function Update-ControlPlusPublishedApplication([string]$PackageRoot) {
    $ErrorActionPreference='Stop'
    $manifest=Read-ControlPlusInstallerManifest $PackageRoot
    $base=Assert-ControlPlusInstallerPlainPath (Join-Path $env:ProgramFiles 'ControlPlus')
    $api=Assert-ControlPlusInstallerPlainPath (Join-Path $base 'api')
    $exe=Join-Path $api 'ControlPlus.Api.exe'
    $service=Get-CimInstance Win32_Service -Filter "Name='ControlPlus'"
    $config=Join-Path $env:ProgramData 'ControlPlus\api-secrets.json'
    Assert-ControlPlusPublishedConfiguration $config
    if (-not $service -and -not (Test-Path -LiteralPath $api)) {
        # Reinstalación después de quitar solo los binarios: comprobar primero el esquema conservado.
        Assert-ControlPlusInstalledHistory $config $manifest.expectedMigrations
        Enable-ControlPlusUpdatedRecovery $PackageRoot $config
        Install-ControlPlusPublishedService (Join-Path $PackageRoot 'api') $api $config | Out-Null
        Register-ControlPlusApplication
        return
    }
    if (-not $service -or $service.PathName.Trim('"') -ine $exe) {throw 'El servicio instalado no utiliza la carpeta oficial de ControlPlus.'}
    $current=Get-ControlPlusInstalledRelease $exe
    if ($current.code -cne 'RECOVERY_INFO_OK') {throw 'No se pudo identificar el esquema instalado.'}
    if (($current.expectedMigrations -join '|') -cne ($manifest.expectedMigrations -join '|')) {
        $expected = @($manifest.expectedMigrations)
        if ($expected.Count -ne 40 -or $expected[-1] -cne '20261216010000_OwnerModulesV1' -or
            ($expected[0..38] -join '|') -cne ($current.expectedMigrations -join '|')) {
            throw 'La versión instalada requiere revisar sus migraciones antes de actualizar.'
        }
        Assert-ControlPlusInstalledHistory $config $expected
    }
    if ([version]$current.productVersion -gt [version]$manifest.productVersion) {throw 'Ya tienes una versión más reciente de ControlPlus.'}
    $id=[guid]::NewGuid().ToString('N')
    $staged=Join-Path $base ('api-nueva-'+$id)
    $old=Join-Path $base ('api-anterior-'+$id)
    $wasRunning=$service.State -eq 'Running'
    $stopped=$false; $moved=$false; $swapped=$false
    try {
        Copy-Item -LiteralPath (Join-Path $PackageRoot 'api') -Destination $staged -Recurse
        foreach ($icon in Get-ChildItem -LiteralPath $api -Filter 'controlplus-*.ico' -File) {
            if ($icon.Name -match '^controlplus-[0-9a-f]{8}\.ico$') {Copy-Item -LiteralPath (Assert-ControlPlusInstallerPlainPath $icon.FullName) -Destination $staged}
        }
        Stop-Service ControlPlus
        $stopped=$true
        Enable-ControlPlusUpdatedRecovery $PackageRoot $config
        Move-Item -LiteralPath $api -Destination $old
        $moved=$true
        Move-Item -LiteralPath $staged -Destination $api
        $swapped=$true
        Start-Service ControlPlus
        $health=(Wait-ControlPlusPublishedHttp '/api/health').Content | ConvertFrom-Json
        if ($health.version -cne $manifest.productVersion) {throw 'El servicio no confirmó la versión nueva.'}
        Wait-ControlPlusPublishedHttp '/api/health/database' 30 | Out-Null
        Register-ControlPlusApplication
    }
    catch {
        if ($swapped) {Stop-Service ControlPlus; Move-Item -LiteralPath $api -Destination $staged}
        if ($moved) {Move-Item -LiteralPath $old -Destination $api}
        if ($stopped -and $wasRunning) {Start-Service ControlPlus}
        throw
    }
    finally {
        if ((Test-Path -LiteralPath $staged) -and (Split-Path -Parent $staged) -eq $base) {Remove-Item -LiteralPath $staged -Recurse -Force}
    }
    if ($moved -and (Split-Path -Parent $old) -eq $base) {
        # Conservar la versión anterior si algún archivo del árbol no es un archivo ordinario.
        if (-not @(Get-ChildItem -LiteralPath $old -Recurse -Force -Attributes ReparsePoint).Count) {Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
