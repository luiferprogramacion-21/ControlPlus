#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]param([System.Management.Automation.PSCredential]$PostgresCredential)
$ErrorActionPreference='Stop'
$helper=Join-Path $PSScriptRoot 'helpers\Install-ControlPlus.Core.ps1'
if(!(Test-Path -LiteralPath $helper)){ $helper=Join-Path $PSScriptRoot '..\installer\Install-ControlPlus.Core.ps1' }
. $helper
$directory=Assert-ControlPlusInstallerPlainPath (Join-Path $env:ProgramData 'ControlPlus')
$configPath=Assert-ControlPlusInstallerPlainPath (Join-Path $directory 'api-secrets.json')
$config=Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$context=@{PgBinDirectory=(Join-Path $env:ProgramFiles 'PostgreSQL\18\bin');PgPort=5432}
$db=New-Object System.Data.Common.DbConnectionStringBuilder
$db.set_ConnectionString($config.ConnectionStrings.ControlPlusDb)
if($db['Database'] -ne 'controlplus' -or $db['Host'] -ne '127.0.0.1' -or
    ($db.ContainsKey('Port') -and $db['Port'] -ne 5432) -or $db['Username'] -ne 'controlplus_app'){
    throw 'Compruebe la instalación local antes de continuar.'
}
$service=Get-Service ControlPlus -ErrorAction SilentlyContinue
if($service -and $service.Status -ne 'Stopped'){throw 'Detenga ControlPlus antes de preparar la recuperación.'}
$private=Assert-ControlPlusInstallerPlainPath (Join-Path $directory 'recuperacion')
[void][IO.Directory]::CreateDirectory($private)
& icacls.exe $private /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if($LASTEXITCODE){throw 'No se pudo proteger la carpeta de recuperación.'}
$credential=$PostgresCredential
if(!$credential){$credential=New-Object Management.Automation.PSCredential('postgres',(Read-Host 'Clave actual de postgres para activar la recuperación local' -AsSecureString))}
$password=$credential.GetNetworkCredential().Password
$temporary=Join-Path $private ('config-'+[guid]::NewGuid().ToString('N')+'.tmp')
try {
    $exists=Invoke-ControlPlusInstallerSql $context postgres "SELECT count(*) FROM pg_database WHERE datname='controlplus_candidata';" $password
    $roleCount=Invoke-ControlPlusInstallerSql $context postgres "SELECT count(*) FROM pg_roles WHERE rolname IN ('controlplus_recovery','controlplus_carga');" $password
    $key=New-ControlPlusInstallerSecret 36
    if($roleCount.Trim() -in @('0','1') -and $exists.Trim() -eq '0'){
        $owner=if($roleCount.Trim() -eq '0'){'CREATE ROLE controlplus_carga NOLOGIN;'}else{''}
        $null=Invoke-ControlPlusInstallerSql $context postgres "BEGIN; $owner CREATE ROLE controlplus_recovery LOGIN PASSWORD '$key'; COMMENT ON ROLE controlplus_recovery IS 'ControlPlus local recovery v1'; COMMIT;" $password
    } else {
        $known=Invoke-ControlPlusInstallerSql $context postgres "SELECT count(*) FROM pg_roles WHERE rolname='controlplus_recovery' AND shobj_description(oid,'pg_authid')='ControlPlus local recovery v1' AND NOT rolsuper AND NOT rolcreatedb AND NOT rolcreaterole;" $password
        if($known.Trim() -ne '1' -or $roleCount.Trim() -ne '2'){throw 'Existen objetos previos que requieren revisión.'}
    }
    if($exists.Trim() -eq '0'){
        $null=Invoke-ControlPlusInstallerSql $context postgres 'CREATE DATABASE controlplus_candidata TEMPLATE controlplus OWNER controlplus_app;' $password
    }
    $load=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Provision-CandidateData.sql'))
    foreach($name in @('controlplus_candidata','controlplus')){
        $null=Invoke-ControlPlusInstallerSql $context $name $load $password
    }
    $switch="\set operation_db controlplus`n\set candidate_db controlplus_candidata`n\set recovery_role controlplus_recovery`n"+[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Provision-DatabaseSwitch.sql'))
    $null=Invoke-ControlPlusInstallerSql $context postgres $switch $password
    $config.ConnectionStrings | Add-Member -Force -NotePropertyName ControlPlusRecovery -NotePropertyValue "Host=127.0.0.1;Port=5432;Database=postgres;Username=controlplus_recovery;Password=$key"
    [IO.File]::WriteAllText($temporary,($config | ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
    $null=Invoke-ControlPlusInstallerSql $context postgres "ALTER ROLE controlplus_recovery PASSWORD '$key';" $password
    [IO.File]::Replace($temporary,$configPath,(Join-Path $private 'config-anterior.json'))
    'REGISTERED_RECOVERY_ACTIVATION_OK'
} finally {
    $password=$null
    $credential=$null
    $key=$null
    if(Test-Path -LiteralPath $temporary){Remove-Item -LiteralPath $temporary -Force}
}
