#requires -Version 5.1
# Motor local de recuperacion. Cargar este archivo no abre conexiones ni cambia servicios.
$script:RecoveryScriptDirectory = $PSScriptRoot

$script:RecoveryHelperRoot = @((Join-Path $script:RecoveryScriptDirectory 'helpers'), (Join-Path $script:RecoveryScriptDirectory '..\installer')) |
    Where-Object { Test-Path -LiteralPath (Join-Path $_ 'Install-ControlPlus.Core.ps1') -PathType Leaf } | Select-Object -First 1
if (-not $script:RecoveryHelperRoot) { throw 'RECOVERY_TOOLS_MISSING' }
. (Join-Path $script:RecoveryHelperRoot 'Install-ControlPlus.Core.ps1')
. (Join-Path $script:RecoveryHelperRoot 'Install-ControlPlus.PostgreSql.ps1')
. (Join-Path $script:RecoveryHelperRoot 'Install-ControlPlus.PublishedService.ps1')

function Write-ControlPlusRecoveryProgress([string]$Stage,[string]$Message,[int]$Percent) {
    [Console]::Out.WriteLine((@{type='progress';stage=$Stage;message=$Message;percent=$Percent}|ConvertTo-Json -Compress))
}

function ConvertTo-ControlPlusRecoveryMap($Value) {
    if ($Value -is [Collections.IDictionary]) { $map=@{}; foreach($key in $Value.Keys){$map[$key]=ConvertTo-ControlPlusRecoveryMap $Value[$key]}; return $map }
    if ($Value -is [pscustomobject]) { $map=@{};foreach($property in $Value.PSObject.Properties){$map[$property.Name]=ConvertTo-ControlPlusRecoveryMap $property.Value};return $map }
    if ($Value -is [array]) { return ,@($Value | ForEach-Object {ConvertTo-ControlPlusRecoveryMap $_}) }
    return $Value
}

function Get-ControlPlusRecoveryContext {
    param([string]$PackageDirectory,[hashtable]$TestContext)
    $context = @{PgBinDirectory='C:\Program Files\PostgreSQL\18\bin';PgPort=5432;ApiPort=5000;DatabaseName='controlplus';
        InstallDirectory=(Join-Path $env:ProgramFiles 'ControlPlus\api');DataDirectory=(Join-Path $env:ProgramData 'ControlPlus');
        RecoveryDirectory=(Join-Path $env:ProgramData 'ControlPlus-Recovery');TestMode=$false;ExistingInstallation=$false}
    if ($TestContext) {
        foreach($key in @('PgBinDirectory','PgPort','ApiPort','DatabaseName','InstallDirectory','DataDirectory','RecoveryDirectory','ApiSourceDirectory','ExistingInstallation','SkipWindowsService')) {
            if (-not $TestContext.ContainsKey($key)) {throw 'RECOVERY_TEST_CONTEXT_INVALID'}
        }
        if ($TestContext.SkipWindowsService -isnot [bool] -or -not $TestContext.SkipWindowsService -or
            $TestContext.ExistingInstallation -isnot [bool] -or [string]$TestContext.DatabaseName -cnotmatch '^controlplus_test_[a-f0-9]{32}$' -or
            [int]$TestContext.PgPort -lt 1024 -or [int]$TestContext.PgPort -gt 65535 -or [int]$TestContext.PgPort -eq 5432 -or
            [int]$TestContext.ApiPort -lt 1024 -or [int]$TestContext.ApiPort -gt 65535 -or [int]$TestContext.ApiPort -eq 5000 -or
            [int]$TestContext.ApiPort -eq [int]$TestContext.PgPort) {throw 'RECOVERY_TEST_CONTEXT_INVALID'}
        foreach($key in @('InstallDirectory','DataDirectory','RecoveryDirectory','ApiSourceDirectory')) {$context[$key]=Assert-ControlPlusInstallerTempPath ([string]$TestContext[$key])}
        foreach($key in @('PgBinDirectory','PgPort','ApiPort','DatabaseName','ExistingInstallation')) {$context[$key]=$TestContext[$key]}
        $context.TestMode=$true
    }
    else {
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
        try {if (-not ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'RECOVERY_WINDOWS_ADMIN_REQUIRED'}} finally {$identity.Dispose()}
        $service=Get-Service -Name ControlPlus -ErrorAction SilentlyContinue
        $context.ExistingInstallation=$null -ne $service
        if ($context.ExistingInstallation) {
            $image=(Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\ControlPlus' -Name ImagePath).ImagePath
            if ($image.Trim('"') -ine (Join-Path $context.InstallDirectory 'ControlPlus.Api.exe')) {throw 'RECOVERY_SERVICE_UNEXPECTED'}
            $context.ApiSourceDirectory=$context.InstallDirectory
        }
        else {
            if ((Test-Path -LiteralPath $context.InstallDirectory) -or (Test-Path -LiteralPath $context.DataDirectory)) {throw 'RECOVERY_PREVIOUS_INSTALLATION'}
            $roots=@($PackageDirectory,(Split-Path -Parent $script:RecoveryScriptDirectory)) | Where-Object {$_}
            $package=$roots | Where-Object {Test-Path -LiteralPath (Join-Path $_ 'api\ControlPlus.Api.exe') -PathType Leaf} | Select-Object -First 1
            if (-not $package) {throw 'RECOVERY_FULL_PACKAGE_REQUIRED'}
            $manifest=Read-ControlPlusInstallerManifest $package
            $context.ApiSourceDirectory=Join-Path $package 'api'; $context.PackageDirectory=$package
            $context.Dependency=$manifest.postgreSql
        }
        foreach($key in @('InstallDirectory','DataDirectory','RecoveryDirectory','ApiSourceDirectory')) {$context[$key]=Assert-ControlPlusInstallerPlainPath $context[$key]}
    }
    $exe=Join-Path $context.ApiSourceDirectory 'ControlPlus.Api.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {throw 'RECOVERY_TOOLS_MISSING'}
    $context.ApiExecutable=$exe
    $context.ConfigurationPath=Join-Path $context.DataDirectory 'api-secrets.json'
    $info=Invoke-ControlPlusInstallerProcess -FilePath $exe -Arguments @('--recovery-info') -WorkingDirectory $context.ApiSourceDirectory -FailureMessage 'RECOVERY_VERSION_UNSUPPORTED'
    try {$metadata=$info|ConvertFrom-Json -ErrorAction Stop} catch {throw 'RECOVERY_VERSION_UNSUPPORTED'}
    if ($metadata.code -cne 'RECOVERY_INFO_OK' -or (@($metadata.expectedMigrations).Count -ne 40 -or $metadata.expectedMigrations[-1] -cne '20261216010000_OwnerModulesV1')) {throw 'RECOVERY_VERSION_UNSUPPORTED'}
    $context.ExpectedMigrations=@($metadata.expectedMigrations); $context.ProductVersion=$metadata.productVersion
    return $context
}

function New-ControlPlusRecoveryPrivateDirectory([string]$Path,[bool]$TestMode) {
    $resolved=Assert-ControlPlusInstallerPlainPath $Path
    if (-not (Test-Path -LiteralPath $resolved)) {New-Item -ItemType Directory -Path $resolved -Force | Out-Null}
    if (-not $TestMode) {
        & icacls.exe $resolved /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
        if ($LASTEXITCODE -ne 0) {throw 'RECOVERY_PRIVATE_DIRECTORY_FAILED'}
    }
    return $resolved
}

function Invoke-ControlPlusRecoverySql([hashtable]$Context,[string]$Database,[string]$Sql,[string]$Password) {
    return Invoke-ControlPlusInstallerSql $Context $Database $Sql $Password 'RECOVERY_DATABASE_COMMAND_FAILED'
}

function Assert-ControlPlusRecoveryServer([hashtable]$Context,[string]$Password) {
    Assert-ControlPlusExistingPostgreSqlPassword $Password
    $rows=@((Invoke-ControlPlusRecoverySql $Context 'postgres' 'SHOW server_version_num; SHOW is_superuser;' $Password) -split '\r?\n' | Where-Object {$_})
    if ($rows.Count -ne 2 -or [int]$rows[0] -lt 180000 -or [int]$rows[0] -ge 190000) {throw 'RECOVERY_POSTGRES_VERSION_UNSUPPORTED'}
    if ($rows[1] -cne 'on') {throw 'RECOVERY_POSTGRES_ADMIN_REQUIRED'}
}

function Get-ControlPlusRecoveryConnection([string]$Connection) {
    Add-Type -AssemblyName System.Data
    $builder=New-Object Data.Common.DbConnectionStringBuilder
    try {$builder.set_ConnectionString($Connection)} catch {throw 'RECOVERY_CONFIGURATION_INVALID'}
    # Usar accesores explicitos: PowerShell 5.1 adapta este objeto como un diccionario.
    $values=@{}
    foreach($key in $builder.get_Keys()){$values[[string]$key]=$builder.get_Item([string]$key)}
    return $values
}

function Get-ControlPlusRecoverySummary([hashtable]$Context,[string]$Database,[string]$Password) {
    $sql=[IO.File]::ReadAllText((Join-Path $script:RecoveryScriptDirectory 'Check-RestoredDatabase.sql'),[Text.Encoding]::UTF8)
    $row=@((Invoke-ControlPlusRecoverySql $Context $Database $sql $Password) -split '\r?\n' | Where-Object {$_})
    if ($row.Count -ne 1) {throw 'RECOVERY_BACKUP_NOT_COMPATIBLE'}
    $parts=$row[0]-split '\|'
    if ($parts.Count -ne 7 -or [int]$parts[0] -ne $Context.ExpectedMigrations.Count -or [int]$parts[2] -ne 1 -or [int]$parts[6] -ne 0) {throw 'RECOVERY_BACKUP_NOT_COMPATIBLE'}
    $nameRows=@((Invoke-ControlPlusRecoverySql $Context $Database "SELECT nombre_comercial FROM configuracion.establecimiento; SELECT count(*) FROM seguridad.usuario u JOIN seguridad.usuario_rol ur ON ur.usuario_id=u.id JOIN seguridad.rol r ON r.id=ur.rol_id WHERE u.activo AND r.codigo='ADMINISTRADOR';" $Password) -split '\r?\n' | Where-Object {$_})
    if ($nameRows.Count -ne 2 -or [int]$nameRows[1] -lt 1) {throw 'RECOVERY_ADMINISTRATOR_MISSING'}
    return @{EstablishmentName=$nameRows[0];Products=[long]$parts[3];Sales=[long]$parts[4];LatestSale=$(if($parts[5]){$parts[5]}else{'No registra ventas'})}
}

function Assert-ControlPlusRecoveryHistory([hashtable]$Context,[string]$Database,[string]$Password) {
    $rows=@((Invoke-ControlPlusRecoverySql $Context $Database 'SELECT "MigrationId" FROM public."__EFMigrationsHistory" ORDER BY "MigrationId";' $Password) -split '\r?\n' | Where-Object {$_})
    if ($rows.Count -ne $Context.ExpectedMigrations.Count -or ($rows -join '|') -cne ($Context.ExpectedMigrations -join '|')) {throw 'RECOVERY_HISTORY_MISMATCH'}
}

function Get-ControlPlusRecoveryFingerprint([hashtable]$Context,[string]$Database,[string]$Password) {
    $tables=@((Invoke-ControlPlusRecoverySql $Context $Database "SELECT quote_ident(n.nspname)||'.'||quote_ident(c.relname) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname IN ('public','auditoria','caja','catalogo','compras','configuracion','seguridad','ventas') ORDER BY n.nspname,c.relname;" $Password) -split '\r?\n' | Where-Object {$_})
    $queries=foreach($table in $tables){$label=$table.Replace("'","''");"SELECT '$label|'||count(*)::text||'|'||md5(coalesce(string_agg(md5(row_to_json(s)::text),'' ORDER BY md5(row_to_json(s)::text)),'')) FROM $table s;"}
    $snapshot=[string](Invoke-ControlPlusRecoverySql $Context $Database ($queries -join "`n") $Password)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($snapshot)))).Replace('-','')}finally{$sha.Dispose()}
}

function Save-ControlPlusRecoveryReceipt([string]$Directory,[hashtable]$Receipt) {
    [IO.File]::WriteAllText((Join-Path $Directory 'receipt.json'),($Receipt|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
}

function Prepare-ControlPlusRecovery {
    param([hashtable]$Request,[string]$PackageDirectory,[hashtable]$TestContext)
    $context=Get-ControlPlusRecoveryContext $PackageDirectory $TestContext
    $id=[guid]::NewGuid().ToString('N');$root=$null;$candidateCreated=$false;$createdRoles=$false;$success=$false
    $candidate=if($context.TestMode){'controlplus_test_'+[guid]::NewGuid().ToString('N')}else{'controlplus_recuperando_'+$id}
    try {
        Write-ControlPlusRecoveryProgress 'checking' 'Comprobando el archivo y la conexión de PostgreSQL.' 5
        if (-not $context.TestMode) {
            $plan=Get-ControlPlusPostgreSqlPlan
            if($plan -eq 'Install') {
                if($context.ExistingInstallation -or -not $context.PackageDirectory){throw 'RECOVERY_FULL_PACKAGE_REQUIRED'}
                Install-ControlPlusPostgreSqlDependency $context.PackageDirectory $context.Dependency ([string]$Request.PostgresPassword) ([string]$Request.PostgresPasswordConfirmation)
            }
        }
        Assert-ControlPlusRecoveryServer $context ([string]$Request.PostgresPassword)
        $file=Assert-ControlPlusInstallerPlainPath ([string]$Request.BackupFile)
        if(-not (Test-Path -LiteralPath $file -PathType Leaf) -or $file -notmatch '(?i)\.dump(\.cpbk)?$'){throw 'RECOVERY_BACKUP_INVALID'}
        $base=New-ControlPlusRecoveryPrivateDirectory $context.RecoveryDirectory $context.TestMode
        $root=New-ControlPlusRecoveryPrivateDirectory (Join-Path $base $id) $context.TestMode
        $plain=Join-Path $root 'prepared.dump'
        $sourceHash=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
        $requestJson=@{source=$file;output=$plain;passphrase=[string]$Request.BackupPassphrase}|ConvertTo-Json -Compress
        $prepared=Invoke-ControlPlusInstallerProcess -FilePath $context.ApiExecutable -Arguments @('--prepare-backup') -Environment @{CONTROLPLUS_RECOVERY_ENABLED='true'} -InputText $requestJson -WorkingDirectory $context.ApiSourceDirectory -FailureMessage 'RECOVERY_BACKUP_KEY_OR_FORMAT_INVALID'
        $requestJson=$null
        if(($prepared|ConvertFrom-Json).code -cne 'RECOVERY_BACKUP_PREPARED'){throw 'RECOVERY_BACKUP_INVALID'}
        $null=Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $context.PgBinDirectory 'pg_restore.exe') -Arguments @('--list',$plain) -FailureMessage 'RECOVERY_BACKUP_INVALID'
        $exists=([string](Invoke-ControlPlusRecoverySql $context 'postgres' "SELECT count(*) FROM pg_database WHERE datname='$($context.DatabaseName)';" $Request.PostgresPassword)).Trim()
        $roleCount=([string](Invoke-ControlPlusRecoverySql $context 'postgres' "SELECT count(*) FROM pg_roles WHERE rolname IN ('controlplus_app','controlplus_backup');" $Request.PostgresPassword)).Trim()
        $configuration=@{};$originalHash=$null
        if($context.ExistingInstallation) {
            if($exists -cne '1' -or $roleCount -cne '2' -or -not (Test-Path -LiteralPath $context.ConfigurationPath -PathType Leaf)){throw 'RECOVERY_CONFIGURATION_INVALID'}
            $configuration=ConvertTo-ControlPlusRecoveryMap (Get-Content -LiteralPath $context.ConfigurationPath -Raw -Encoding UTF8|ConvertFrom-Json)
            $originalHash=(Get-FileHash -LiteralPath $context.ConfigurationPath -Algorithm SHA256).Hash
            $connection=Get-ControlPlusRecoveryConnection ([string]$configuration.ConnectionStrings.ControlPlusDb)
            if([string]$connection['Database'] -cne $context.DatabaseName -or [int]$connection['Port'] -ne $context.PgPort -or [string]$connection['Host'] -notin @('127.0.0.1','localhost') -or [string]$connection['Username'] -cne 'controlplus_app'){throw 'RECOVERY_CONFIGURATION_INVALID'}
        }
        else {
            if($exists -cne '0' -or $roleCount -cne '0'){throw 'RECOVERY_PREVIOUS_INSTALLATION'}
            if($Request.OriginalConfigurationPath) {
                $configFile=Assert-ControlPlusInstallerPlainPath ([string]$Request.OriginalConfigurationPath)
                try{$configuration=ConvertTo-ControlPlusRecoveryMap (Get-Content -LiteralPath $configFile -Raw -Encoding UTF8|ConvertFrom-Json)}catch{throw 'RECOVERY_CONFIGURATION_INVALID'}
            }
            foreach($section in @('Jwt','Installation','Backup','ConnectionStrings')){if(-not $configuration.ContainsKey($section) -or $configuration[$section] -isnot [hashtable]){$configuration[$section]=@{}}}
            if(([Text.Encoding]::UTF8.GetByteCount([string]$configuration.Jwt.SigningKey)) -lt 64){$configuration.Jwt.SigningKey=New-ControlPlusInstallerSecret 64}
            if(([Text.Encoding]::UTF8.GetByteCount([string]$configuration.Installation.MasterKey)) -lt 32){$configuration.Installation.MasterKey=New-ControlPlusInstallerSecret 48}
            $appPassword=New-ControlPlusInstallerSecret 36;$backupPassword=New-ControlPlusInstallerSecret 36
            $null=Invoke-ControlPlusRecoverySql $context 'postgres' "BEGIN; CREATE ROLE controlplus_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION PASSWORD '$appPassword'; CREATE ROLE controlplus_backup LOGIN NOSUPERUSER CREATEDB NOCREATEROLE NOREPLICATION PASSWORD '$backupPassword'; GRANT pg_read_all_data TO controlplus_backup; COMMIT;" $Request.PostgresPassword
            $createdRoles=$true
            $configuration.ConnectionStrings.ControlPlusDb="Host=127.0.0.1;Port=$($context.PgPort);Database=$($context.DatabaseName);Username=controlplus_app;Password=$appPassword"
            $configuration.ConnectionStrings.ControlPlusBackup="Host=127.0.0.1;Port=$($context.PgPort);Database=$($context.DatabaseName);Username=controlplus_backup;Password=$backupPassword"
            $configuration.Backup.Enabled=$true;$configuration.Backup.PgBinDirectory=$context.PgBinDirectory
            $configuration.Backup.StagingDirectory=Join-Path $context.DataDirectory 'respaldos-trabajo'
            $configuration.Backup.DatabaseDriveRoot=[IO.Path]::GetPathRoot($context.DataDirectory)
            if($Request.BackupPassphrase){$configuration.Backup.EncryptionPassphrase=[string]$Request.BackupPassphrase}
            if(([string]$configuration.Backup.EncryptionPassphrase).Length -lt 12){throw 'RECOVERY_FUTURE_BACKUP_KEY_REQUIRED'}
            $configuration.Urls="http://localhost:$($context.ApiPort)"
        }
        Write-ControlPlusRecoveryProgress 'restoring' 'Preparando la copia en una base separada. Los datos actuales siguen disponibles.' 25
        $null=Invoke-ControlPlusRecoverySql $context 'postgres' "CREATE DATABASE $candidate OWNER controlplus_app; GRANT CONNECT ON DATABASE $candidate TO controlplus_backup;" $Request.PostgresPassword
        $candidateCreated=$true
        # Los permisos del respaldo pueden mencionar al propietario sin login de la carga local.
        $null=Invoke-ControlPlusRecoverySql $context 'postgres' @'
DO $$ BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='controlplus_carga') THEN
        CREATE ROLE controlplus_carga NOLOGIN;
    ELSIF EXISTS (SELECT FROM pg_roles WHERE rolname='controlplus_carga' AND (rolcanlogin OR rolsuper))
          OR EXISTS (SELECT FROM pg_auth_members WHERE roleid='controlplus_carga'::regrole) THEN
        RAISE EXCEPTION 'RECOVERY_INVALID_OWNER';
    END IF;
END $$;
'@ $Request.PostgresPassword
        $null=Invoke-ControlPlusInstallerPgProcess -FilePath (Join-Path $context.PgBinDirectory 'pg_restore.exe') -Arguments @('-w','-h','127.0.0.1','-p',[string]$context.PgPort,'-U','postgres','-d',$candidate,'--exit-on-error','--single-transaction',$plain) -Password ([string]$Request.PostgresPassword) -TimeoutSeconds 900 -FailureMessage 'RECOVERY_BACKUP_RESTORE_FAILED'
        Assert-ControlPlusRecoveryHistory $context $candidate $Request.PostgresPassword
        $privileges=[IO.File]::ReadAllText((Join-Path $script:RecoveryScriptDirectory 'Restore-AppPrivileges.sql'),[Text.Encoding]::UTF8)
        $null=Invoke-ControlPlusRecoverySql $context $candidate $privileges $Request.PostgresPassword
        $summary=Get-ControlPlusRecoverySummary $context $candidate $Request.PostgresPassword
        $summary.BackupFile=[IO.Path]::GetFileName($file)
        # Solo la candidata: cerrar sesiones evita renovar tokens anteriores despues de recuperar.
        $prepareSql=[IO.File]::ReadAllText((Join-Path $script:RecoveryScriptDirectory 'Prepare-RecoveredDatabase.sql'),[Text.Encoding]::UTF8)
        $prepareSql=$prepareSql.Replace('{{RECEIPT_ID}}',$id).Replace('{{NEW_COMPUTER}}',$(if($context.ExistingInstallation){'false'}else{'true'}))
        $null=Invoke-ControlPlusRecoverySql $context $candidate $prepareSql $Request.PostgresPassword
        $candidateProof=([string](Invoke-ControlPlusRecoverySql $context $candidate "SELECT count(*) FROM auditoria.evento_auditoria WHERE correlacion_id='$id' AND accion='RECUPERAR_OPERACION';" $Request.PostgresPassword)).Trim()
        if($candidateProof -cne '1'){throw 'RECOVERY_CANDIDATE_INVALID'}
        $configPath=Join-Path $root 'recovered-configuration.json'
        [IO.File]::WriteAllText($configPath,($configuration|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
        $receipt=@{ReceiptId=$id;Status='prepared';Candidate=$candidate;CandidateFingerprint=(Get-ControlPlusRecoveryFingerprint $context $candidate $Request.PostgresPassword);SourcePath=$file;SourceHash=$sourceHash;PlainHash=(Get-FileHash -LiteralPath $plain -Algorithm SHA256).Hash;Context=$context;
            ConfigurationHash=(Get-FileHash -LiteralPath $configPath -Algorithm SHA256).Hash;OriginalConfigurationHash=$originalHash;CreatedRoles=$createdRoles;Summary=$summary;PreparedAtUtc=[DateTime]::UtcNow.ToString('o')}
        Save-ControlPlusRecoveryReceipt $root $receipt
        $success=$true
        Write-ControlPlusRecoveryProgress 'ready' 'La copia es compatible. Revisa el resumen antes de recuperar la operación.' 75
        return @{ReceiptId=$id;Summary=$summary;ReplacesExisting=[bool]$context.ExistingInstallation;code='RECOVERY_PREPARED'}
    }
    finally {
        if(-not $success) {
            if($candidateCreated){try{$null=Invoke-ControlPlusRecoverySql $context 'postgres' "DROP DATABASE IF EXISTS $candidate WITH (FORCE);" $Request.PostgresPassword}catch{}}
            if($createdRoles){try{$null=Invoke-ControlPlusRecoverySql $context 'postgres' 'DROP ROLE controlplus_backup; DROP ROLE controlplus_app;' $Request.PostgresPassword}catch{}}
            if($root -and (Test-Path -LiteralPath (Join-Path $root 'prepared.dump'))){Remove-Item -LiteralPath (Join-Path $root 'prepared.dump') -Force -ErrorAction SilentlyContinue}
        }
    }
}

function Read-ControlPlusRecoveryReceipt {
    param([string]$ReceiptId,[string]$PackageDirectory,[hashtable]$TestContext,[switch]$AllowExpired)
    if($ReceiptId -cnotmatch '^[a-f0-9]{32}$'){throw 'RECOVERY_PREPARATION_CHANGED'}
    $context=Get-ControlPlusRecoveryContext $PackageDirectory $TestContext
    $root=Assert-ControlPlusInstallerPlainPath (Join-Path $context.RecoveryDirectory $ReceiptId)
    try{$receipt=ConvertTo-ControlPlusRecoveryMap (Get-Content -LiteralPath (Join-Path $root 'receipt.json') -Raw -Encoding UTF8|ConvertFrom-Json)}catch{throw 'RECOVERY_PREPARATION_CHANGED'}
    if($receipt.ReceiptId -cne $ReceiptId -or $receipt.Status -cne 'prepared' -or
        (-not $AllowExpired -and ([DateTime]::UtcNow-[DateTime]::Parse($receipt.PreparedAtUtc).ToUniversalTime()).TotalHours -gt 24)){throw 'RECOVERY_PREPARATION_CHANGED'}
    foreach($key in @('PgBinDirectory','PgPort','ApiPort','DatabaseName','InstallDirectory','DataDirectory','RecoveryDirectory','ApiSourceDirectory','TestMode','ExistingInstallation','ProductVersion')) {
        if([string]$receipt.Context[$key] -cne [string]$context[$key]){throw 'RECOVERY_PREPARATION_CHANGED'}
    }
    $candidatePattern=if($context.TestMode){'^controlplus_test_[a-f0-9]{32}$'}else{'^controlplus_recuperando_[a-f0-9]{32}$'}
    if($receipt.Candidate -cnotmatch $candidatePattern -or $receipt.Candidate -ceq $context.DatabaseName){throw 'RECOVERY_PREPARATION_CHANGED'}
    $receipt.Root=$root;$receipt.Context=$context
    return $receipt
}

function Start-ControlPlusRecoveryTestApi {
    param([hashtable]$Context,[hashtable]$Configuration,[hashtable]$TestContext)
    $environment=@{ASPNETCORE_ENVIRONMENT='Production';DOTNET_ENVIRONMENT='Production';Security__AllowIsolatedTestDatabase='true';Backup__Enabled='false';
        ASPNETCORE_URLS="http://127.0.0.1:$($Context.ApiPort)";ConnectionStrings__ControlPlusDb=[string]$Configuration.ConnectionStrings.ControlPlusDb;
        ConnectionStrings__ControlPlusBackup=[string]$Configuration.ConnectionStrings.ControlPlusBackup;Jwt__SigningKey=[string]$Configuration.Jwt.SigningKey;
        Installation__MasterKey=[string]$Configuration.Installation.MasterKey;Security__CredentialFormat='PIN4'}
    $process=New-ControlPlusInstallerProcess -FilePath (Join-Path $Context.InstallDirectory 'ControlPlus.Api.exe') -Arguments @() -Environment $environment -WorkingDirectory $Context.InstallDirectory
    if(-not $process.Start()){throw 'RECOVERY_SERVICE_START_FAILED'}
    $process.StandardInput.Close()
    $TestContext.TestApiProcess=$process;$TestContext.TestApiOutput=$process.StandardOutput.ReadToEndAsync();$TestContext.TestApiError=$process.StandardError.ReadToEndAsync()
}

function Stop-ControlPlusRecoveryApplication {
    param([hashtable]$Context,[hashtable]$TestContext)
    if($Context.TestMode) {
        if($TestContext.TestApiProcess -and -not $TestContext.TestApiProcess.HasExited){$TestContext.TestApiProcess.Kill();$TestContext.TestApiProcess.WaitForExit()}
    }
    else {
        $service=Get-Service ControlPlus -ErrorAction SilentlyContinue
        if($service -and $service.Status -ne 'Stopped'){Stop-Service ControlPlus; (Get-Service ControlPlus).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(60))}
    }
}

function Assert-ControlPlusRecoveryCurrentConfiguration([hashtable]$Receipt) {
    $context=$Receipt.Context
    if($context.ExistingInstallation -and ((Get-FileHash -LiteralPath $context.ConfigurationPath -Algorithm SHA256).Hash -cne $Receipt.OriginalConfigurationHash)){throw 'RECOVERY_PREPARATION_CHANGED'}
    if((Get-FileHash -LiteralPath (Join-Path $Receipt.Root 'recovered-configuration.json') -Algorithm SHA256).Hash -cne $Receipt.ConfigurationHash){throw 'RECOVERY_PREPARATION_CHANGED'}
}

function Complete-ControlPlusRecovery {
    param([hashtable]$Request,[string]$PackageDirectory,[hashtable]$TestContext)
    if([string]$Request.Confirmation -cne 'RESTAURAR'){throw 'RECOVERY_CONFIRMATION_REQUIRED'}
    $receipt=Read-ControlPlusRecoveryReceipt ([string]$Request.ReceiptId) $PackageDirectory $TestContext
    $context=$receipt.Context;$root=$receipt.Root;$candidate=$receipt.Candidate;$password=[string]$Request.PostgresPassword
    Assert-ControlPlusRecoveryServer $context $password
    $mutex=New-Object Threading.Mutex($false,('Global\ControlPlusRecovery-'+$context.PgPort));$locked=$false
    $swapped=$false;$stopped=$false;$newServiceInstalled=$false;$newFilesCreated=$false;$previous=$null;$failed=$null
    $configuration=ConvertTo-ControlPlusRecoveryMap (Get-Content -LiteralPath (Join-Path $root 'recovered-configuration.json') -Raw -Encoding UTF8|ConvertFrom-Json)
    try {
        try{$locked=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(-not $locked){throw 'RECOVERY_ANOTHER_OPERATION_RUNNING'}
        Assert-ControlPlusRecoveryCurrentConfiguration $receipt
        if((Get-FileHash -LiteralPath $receipt.SourcePath -Algorithm SHA256).Hash -cne $receipt.SourceHash -or
            (Get-FileHash -LiteralPath (Join-Path $root 'prepared.dump') -Algorithm SHA256).Hash -cne $receipt.PlainHash){throw 'RECOVERY_PREPARATION_CHANGED'}
        Assert-ControlPlusRecoveryHistory $context $candidate $password
        if((Get-ControlPlusRecoveryFingerprint $context $candidate $password) -cne $receipt.CandidateFingerprint){throw 'RECOVERY_PREPARATION_CHANGED'}
        $summary=Get-ControlPlusRecoverySummary $context $candidate $password
        foreach($key in @('EstablishmentName','Products','Sales','LatestSale')){if([string]$summary[$key] -cne [string]$receipt.Summary[$key]){throw 'RECOVERY_PREPARATION_CHANGED'}}
        $proof=([string](Invoke-ControlPlusRecoverySql $context $candidate "SELECT count(*) FROM auditoria.evento_auditoria WHERE correlacion_id='$($receipt.ReceiptId)' AND accion='RECUPERAR_OPERACION';" $password)).Trim()
        if($proof -cne '1'){throw 'RECOVERY_CANDIDATE_INVALID'}
        $currentExists=([string](Invoke-ControlPlusRecoverySql $context 'postgres' "SELECT count(*) FROM pg_database WHERE datname='$($context.DatabaseName)';" $password)).Trim() -ceq '1'
        if($currentExists -ne [bool]$context.ExistingInstallation){throw 'RECOVERY_PREPARATION_CHANGED'}
        Write-ControlPlusRecoveryProgress 'applying' 'Deteniendo ControlPlus para aplicar la recuperación confirmada.' 80
        $stopped=$context.ExistingInstallation
        Stop-ControlPlusRecoveryApplication $context $TestContext
        if($context.ExistingInstallation) {
            $safety=Join-Path $root 'before-recovery.dump'
            $null=Invoke-ControlPlusInstallerPgProcess -FilePath (Join-Path $context.PgBinDirectory 'pg_dump.exe') -Arguments @('-w','-h','127.0.0.1','-p',[string]$context.PgPort,'-U','postgres','-d',$context.DatabaseName,'-Fc','-f',$safety) -Password $password -TimeoutSeconds 900 -FailureMessage 'RECOVERY_SAFETY_BACKUP_FAILED'
            $null=Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $context.PgBinDirectory 'pg_restore.exe') -Arguments @('--list',$safety) -FailureMessage 'RECOVERY_SAFETY_BACKUP_FAILED'
            Copy-Item -LiteralPath $context.ConfigurationPath -Destination (Join-Path $root 'before-configuration.json')
            $previous=if($context.TestMode){'controlplus_test_'+[guid]::NewGuid().ToString('N')}else{'controlplus_anterior_'+[DateTime]::UtcNow.ToString('yyyyMMddHHmmss')}
            if(([string](Invoke-ControlPlusRecoverySql $context 'postgres' "SELECT count(*) FROM pg_database WHERE datname='$previous';" $password)).Trim() -cne '0'){throw 'RECOVERY_PREPARATION_CHANGED'}
        }
        if ($context.ExistingInstallation) {
            $policy = ([string](Invoke-ControlPlusRecoverySql $context $context.DatabaseName @'
SELECT id::text || '|' || creditos_pausados::int || '|' || apartados_pausados::int
FROM configuracion.instalacion WHERE activo;
'@ $password)).Trim()
            if ($policy -cnotmatch '^([a-f0-9-]{36})\|([01])\|([01])$') { throw 'RECOVERY_MODULE_STATE_UNAVAILABLE' }
            $installationId = [guid]::Parse($Matches[1]).ToString()
            $creditsPaused = [int]$Matches[2]
            $layawaysPaused = [int]$Matches[3]
            $updated = Invoke-ControlPlusRecoverySql $context $candidate @"
WITH applied AS (
    UPDATE configuracion.instalacion
    SET creditos_pausados = ($creditsPaused = 1), apartados_pausados = ($layawaysPaused = 1), version = version + 1
    WHERE activo AND id = '$installationId'
    RETURNING id
)
SELECT count(*) FROM applied;
"@ $password
            if (([string]$updated).Trim() -cne '1') { throw 'RECOVERY_MODULE_STATE_UNAVAILABLE' }
        }
        $renameCurrent=if($previous){"ALTER DATABASE $($context.DatabaseName) RENAME TO $previous;"}else{''}
        $swap="SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('$($context.DatabaseName)','$candidate') AND pid<>pg_backend_pid(); BEGIN; $renameCurrent ALTER DATABASE $candidate RENAME TO $($context.DatabaseName); COMMIT;"
        $receipt.Status='applying';$receipt.PreviousDatabase=$previous;Save-ControlPlusRecoveryReceipt $root $receipt
        $null=Invoke-ControlPlusRecoverySql $context 'postgres' $swap $password
        $swapped=$true
        if($TestContext -and $TestContext.ContainsKey('FailAfterSwap') -and $TestContext.FailAfterSwap){throw 'RECOVERY_TEST_HEALTH_FAILURE'}
        if(-not $context.ExistingInstallation) {
            if((Test-Path -LiteralPath $context.DataDirectory) -or (Test-Path -LiteralPath $context.InstallDirectory)){throw 'RECOVERY_PREPARATION_CHANGED'}
            $newFilesCreated=$true
            $null=New-ControlPlusRecoveryPrivateDirectory $context.DataDirectory $context.TestMode
            [IO.File]::WriteAllText($context.ConfigurationPath,($configuration|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
            if($context.TestMode) {
                New-Item -ItemType Directory -Path $context.InstallDirectory -Force | Out-Null
                foreach($entry in Get-ChildItem -LiteralPath $context.ApiSourceDirectory -Force){Copy-Item -LiteralPath $entry.FullName -Destination $context.InstallDirectory -Recurse}
            }
            else {
                $null=Invoke-ControlPlusInstallerProcess -FilePath (Join-Path $env:WINDIR 'System32\icacls.exe') `
                    -Arguments @($context.ConfigurationPath,'/inheritance:r','/grant:r','*S-1-5-18:F','*S-1-5-32-544:F') `
                    -FailureMessage 'RECOVERY_CONFIGURATION_PERMISSIONS_FAILED'
                $newServiceInstalled=$true
                $null=Install-ControlPlusPublishedService -SourceDirectory $context.ApiSourceDirectory -InstallDirectory $context.InstallDirectory -ConfigurationPath $context.ConfigurationPath
            }
        }
        if($TestContext -and $TestContext.ContainsKey('FailAfterFiles') -and $TestContext.FailAfterFiles){throw 'RECOVERY_TEST_FILES_FAILURE'}
        if($context.TestMode){Start-ControlPlusRecoveryTestApi $context $configuration $TestContext}
        elseif($context.ExistingInstallation){Start-Service ControlPlus}
        $url="http://127.0.0.1:$($context.ApiPort)"
        Wait-ControlPlusInstallerHealth $url
        $health=Invoke-RestMethod -Uri ($url+'/api/health') -TimeoutSec 10
        if($health.version -cne $context.ProductVersion){throw 'RECOVERY_SERVICE_VERSION_MISMATCH'}
        $receipt.Status='completed';$receipt.CompletedAtUtc=[DateTime]::UtcNow.ToString('o');$receipt.SafetyBackupHash=$(if($previous){(Get-FileHash -LiteralPath (Join-Path $root 'before-recovery.dump') -Algorithm SHA256).Hash}else{$null})
        Save-ControlPlusRecoveryReceipt $root $receipt
        Remove-Item -LiteralPath (Join-Path $root 'prepared.dump') -Force -ErrorAction SilentlyContinue
        Write-ControlPlusRecoveryProgress 'finished' 'La recuperación terminó. Inicia sesión y revisa ventas, caja y existencias.' 100
        return @{code='CONTROLPLUS_RECOVERY_OK';ReceiptId=$receipt.ReceiptId;url=$url;PreviousDatabase=$previous;Summary=$receipt.Summary;ReplacesExisting=[bool]$context.ExistingInstallation}
    }
    catch {
        $failed=$_.Exception.Message
        if($swapped) {
            try {
                Stop-ControlPlusRecoveryApplication $context $TestContext
                $rollback="SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('$($context.DatabaseName)','$previous') AND pid<>pg_backend_pid(); BEGIN; ALTER DATABASE $($context.DatabaseName) RENAME TO $candidate; "
                if($previous){$rollback+="ALTER DATABASE $previous RENAME TO $($context.DatabaseName); "}
                $rollback+='COMMIT;'
                $null=Invoke-ControlPlusRecoverySql $context 'postgres' $rollback $password
                $receipt.Status='prepared';$receipt.LastApply='rolled-back';Save-ControlPlusRecoveryReceipt $root $receipt
                if($context.ExistingInstallation) {
                    if($context.TestMode){Start-ControlPlusRecoveryTestApi $context $configuration $TestContext}else{Start-Service ControlPlus}
                    Wait-ControlPlusInstallerHealth "http://127.0.0.1:$($context.ApiPort)"
                }
                elseif($newServiceInstalled -and -not $context.TestMode) {
                    & (Join-Path $env:SystemRoot 'System32\sc.exe') delete ControlPlus | Out-Null
                    if($LASTEXITCODE -ne 0){throw 'RECOVERY_SERVICE_REMOVE_FAILED'}
                }
                if(-not $context.ExistingInstallation -and $newFilesCreated) {
                    # Solo las dos carpetas creadas por este intento; conservarlas bajo el recibo privado.
                    foreach($key in @('InstallDirectory','DataDirectory')) {
                        $owned=Assert-ControlPlusInstallerPlainPath ([string]$context[$key])
                        if($context.TestMode){$null=Assert-ControlPlusInstallerTempPath $owned}
                        else {
                            $expected=if($key -eq 'InstallDirectory'){Join-Path $env:ProgramFiles 'ControlPlus\api'}else{Join-Path $env:ProgramData 'ControlPlus'}
                            if($owned -ine [IO.Path]::GetFullPath($expected)){throw 'RECOVERY_PREPARATION_CHANGED'}
                        }
                        $saved=Join-Path $root ('failed-'+$key+'-'+[guid]::NewGuid().ToString('N'))
                        if(Test-Path -LiteralPath $owned){Move-Item -LiteralPath $owned -Destination $saved -ErrorAction Stop}
                    }
                }
            }
            catch { $receipt.Status='rollback-failed';Save-ControlPlusRecoveryReceipt $root $receipt;throw 'RECOVERY_ROLLBACK_FAILED' }
            throw 'RECOVERY_APPLY_FAILED_ROLLED_BACK'
        }
        if($stopped) {
            if($context.TestMode){Start-ControlPlusRecoveryTestApi $context $configuration $TestContext}else{Start-Service ControlPlus -ErrorAction SilentlyContinue}
        }
        if($failed -cmatch '^RECOVERY_[A-Z_]+$'){throw $failed};throw 'RECOVERY_APPLY_FAILED'
    }
    finally {if($locked){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

function Discard-ControlPlusRecovery {
    param([hashtable]$Request,[string]$PackageDirectory,[hashtable]$TestContext)
    $receipt=Read-ControlPlusRecoveryReceipt ([string]$Request.ReceiptId) $PackageDirectory $TestContext -AllowExpired
    $context=$receipt.Context
    $mutex=New-Object Threading.Mutex($false,('Global\ControlPlusRecovery-'+$context.PgPort));$locked=$false
    try {
        try{$locked=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(-not $locked){throw 'RECOVERY_ANOTHER_OPERATION_RUNNING'}
        Assert-ControlPlusRecoveryServer $context ([string]$Request.PostgresPassword)
        $null=Invoke-ControlPlusRecoverySql $context 'postgres' "DROP DATABASE $($receipt.Candidate) WITH (FORCE);" $Request.PostgresPassword
        if($receipt.CreatedRoles) {
            if(([string](Invoke-ControlPlusRecoverySql $context 'postgres' "SELECT count(*) FROM pg_database WHERE datname='$($context.DatabaseName)';" $Request.PostgresPassword)).Trim() -cne '0'){throw 'RECOVERY_PREPARATION_CHANGED'}
            $null=Invoke-ControlPlusRecoverySql $context 'postgres' 'DROP ROLE controlplus_backup; DROP ROLE controlplus_app;' $Request.PostgresPassword
        }
        $receipt.Status='discarded';Save-ControlPlusRecoveryReceipt $receipt.Root $receipt
        foreach($name in @('prepared.dump','recovered-configuration.json')){if(Test-Path -LiteralPath (Join-Path $receipt.Root $name)){Remove-Item -LiteralPath (Join-Path $receipt.Root $name) -Force}}
        return @{code='RECOVERY_DISCARDED';ReceiptId=$receipt.ReceiptId}
    }
    finally {if($locked){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
