#requires -Version 5.1
[CmdletBinding()]param([string]$PgBinDirectory='C:\Program Files\PostgreSQL\18\bin')
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('ControlPlus-Recuperacion-Prueba-'+[guid]::NewGuid().ToString('N'))
$data=Join-Path $root 'pgdata'
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$port=$listener.LocalEndpoint.Port
$listener.Stop()
if($port -in @(5432,5000)){throw 'El puerto de prueba debe ser independiente.'}
$database='controlplus_test_'+[guid]::NewGuid().ToString('N')
$candidate=$database+'_candidata'
$started=$false
function Invoke-Sql([string]$Db,[string]$Sql,[string]$User='postgres'){
    if($Db -notin @('postgres',$database,$candidate)){throw 'Base de prueba inválida.'}
    $result=$Sql | & (Join-Path $PgBinDirectory 'psql.exe') -X -w -h 127.0.0.1 -p $port -U $User -d $Db -v ON_ERROR_STOP=1 -Atq -f -
    if($LASTEXITCODE){throw 'Falló la comprobación en la base temporal.'}
    return $result
}
try {
    New-Item -ItemType Directory -Path $root | Out-Null
    $secret=[guid]::NewGuid().ToString('N')+[guid]::NewGuid().ToString('N')
    $passFile=Join-Path $root 'init-password'
    [IO.File]::WriteAllText($passFile,$secret)
    & (Join-Path $PgBinDirectory 'initdb.exe') -D $data -U postgres --auth=scram-sha-256 --pwfile=$passFile --encoding=UTF8 --no-locale --no-instructions --no-sync | Out-Null
    if($LASTEXITCODE){throw 'No se pudo crear el clúster temporal.'}
    Remove-Item -LiteralPath $passFile -Force
    $arguments='start -w -D "'+$data+'" -l "'+(Join-Path $root 'postgres.log')+'" -o "-h 127.0.0.1 -p '+$port+'"'
    $ctl=Start-Process -WindowStyle Hidden -PassThru -FilePath (Join-Path $PgBinDirectory 'pg_ctl.exe') -ArgumentList $arguments
    if(-not $ctl.WaitForExit(65000) -or $ctl.ExitCode){throw 'No se pudo arrancar el clúster temporal.'}
    $started=$true
    $oldPassword=$env:PGPASSWORD
    $env:PGPASSWORD=$secret
    Invoke-Sql postgres "CREATE ROLE controlplus_carga NOLOGIN; CREATE ROLE controlplus_recovery LOGIN PASSWORD '$secret'; CREATE DATABASE $database;"
    $seed="CREATE SCHEMA configuracion; CREATE SCHEMA auditoria; CREATE SCHEMA seguridad; CREATE SCHEMA caja; CREATE SCHEMA ventas; CREATE SCHEMA compras; CREATE SCHEMA catalogo; CREATE TABLE ventas.ejemplo(id int PRIMARY KEY, descripcion text); INSERT INTO ventas.ejemplo VALUES(1,'actual');"
    Invoke-Sql $database $seed
    Invoke-Sql postgres "CREATE DATABASE $candidate TEMPLATE $database;"
    $provision=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Provision-CandidateData.sql'))
    Invoke-Sql $candidate $provision
    Invoke-Sql $database $provision
    $switch=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Provision-DatabaseSwitch.sql'))
    Invoke-Sql postgres ("\set operation_db $database`n\set candidate_db $candidate`n\set recovery_role controlplus_recovery`n"+$switch)
    Invoke-Sql $candidate @'
BEGIN;
SELECT controlplus_recuperacion.cargar('iniciar','','','null');
SELECT controlplus_recuperacion.cargar('filas','ventas','ejemplo','[{"id":2,"descripcion":"recuperada"}]');
COMMIT;
'@ controlplus_recovery
    Invoke-Sql postgres "SELECT controlplus_recuperacion.intercambiar((SELECT oid FROM pg_database WHERE datname='$database'),(SELECT oid FROM pg_database WHERE datname='$candidate'));" controlplus_recovery
    if((Invoke-Sql $database 'SELECT descripcion FROM ventas.ejemplo') -ne 'recuperada' -or
        (Invoke-Sql $candidate 'SELECT descripcion FROM ventas.ejemplo') -ne 'actual'){throw 'No se conservaron ambas bases.'}
    Invoke-Sql $database @'
DO $$ BEGIN
    BEGIN
        PERFORM controlplus_recuperacion.cargar('iniciar','','','null');
        RAISE EXCEPTION 'El trabajador pudo escribir en la base activa.';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'RECOVERY_CANDIDATE_REQUIRED' THEN RAISE; END IF;
    END;
END $$;
'@ controlplus_recovery
    'REGISTERED_RECOVERY_DATABASE_TEST_OK'
}
finally {
    if($started){
        $env:PGPASSWORD=$oldPassword
        & (Join-Path $PgBinDirectory 'pg_ctl.exe') stop -D $data -m fast -w | Out-Null
    }
    $target=[IO.Path]::GetFullPath($root)
    if((Split-Path -Parent $target) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and (Split-Path -Leaf $target) -match '^ControlPlus-Recuperacion-Prueba-[a-f0-9]{32}$' -and (Test-Path -LiteralPath $target) -and !(Test-Path (Join-Path $data 'postmaster.pid'))){
        Remove-Item -LiteralPath $target -Recurse -Force
    }
}
