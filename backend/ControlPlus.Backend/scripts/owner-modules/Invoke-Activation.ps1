#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param([switch]$UsePostgresCredential, [string]$PublishedApiDirectory)

# Activa los controles de altas de créditos y apartados (historial 39 a 40).
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$target = '20261216010000_OwnerModulesV1'
$previous = '20261124020000_ClosedShiftPaymentCorrectionV1'
$pgBin = 'C:\Program Files\PostgreSQL\18\bin'
$dotnet = 'C:\Program Files\dotnet\dotnet.exe'
$apiProject = Join-Path $repo 'ControlPlus.Api\ControlPlus.Api.csproj'
$preflight = Join-Path $PSScriptRoot 'Preflight.sql'
$postflight = Join-Path $PSScriptRoot 'Postflight.sql'
$saved = @{}
$password = $null
$connectionString = $null
$securePassword = $null
foreach ($name in @('PGPASSWORD','PGOPTIONS','PGCONNECT_TIMEOUT',
    'ConnectionStrings__ControlPlusDb','CONTROLPLUS_MIGRATIONS_ENABLED',
    'DOTNET_ENVIRONMENT','ASPNETCORE_ENVIRONMENT')) {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

function Invoke-Checked([string]$Program, [string[]]$Arguments,
    [string]$Out, [string]$Err, [string]$Stage, [string]$Work = $repo) {
    $quoted = @($Arguments | ForEach-Object {
        if ($_ -match '"') { throw 'Un argumento contiene un carácter no permitido.' }
        '"' + $_ + '"'
    })
    $process = Start-Process -FilePath $Program -ArgumentList $quoted `
        -WorkingDirectory $Work -WindowStyle Hidden -Wait -PassThru `
        -RedirectStandardOutput $Out -RedirectStandardError $Err
    if ($process.ExitCode -ne 0) {
        throw "$Stage falló; exit=$($process.ExitCode). Conserve la evidencia y no reintente automáticamente."
    }
}

try {
    if (-not $UsePostgresCredential) {
        throw 'Esta migración requiere -UsePostgresCredential (propietario del esquema).'
    }
    $service = Get-Service -Name 'ControlPlus' -ErrorAction SilentlyContinue
    if ($service -and $service.Status -ne 'Stopped') {
        throw 'Detenga primero el servicio ControlPlus: Stop-Service ControlPlus.'
    }
    $required = @($preflight,$postflight,(Join-Path $pgBin 'psql.exe'),(Join-Path $pgBin 'pg_dump.exe'),(Join-Path $pgBin 'pg_restore.exe'))
    if ($PublishedApiDirectory) {
        $migrationWork = (Resolve-Path -LiteralPath $PublishedApiDirectory).Path
        $migrationProgram = Join-Path $migrationWork 'ControlPlus.Api.exe'
        $migrationArguments = @()
        $required += $migrationProgram
    } else {
        $required += @($dotnet,$apiProject,(Join-Path $repo "ControlPlus.Infrastructure\Persistence\Migrations\$target.cs"))
    }
    foreach ($file in $required) { if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Falta $file" } }

    $securePassword = Read-Host 'Contraseña de postgres (oculta)' -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
    try { $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
    if ([string]::IsNullOrWhiteSpace($password)) { throw 'La contraseña está vacía.' }
    $builder = [System.Data.Common.DbConnectionStringBuilder]::new()
    $builder.set_ConnectionString('Host=127.0.0.1;Port=5432;Username=postgres')
    $builder.set_Item('Password', $password)
    $env:PGPASSWORD = $password
    $env:PGCONNECT_TIMEOUT = '5'
    Remove-Item Env:PGOPTIONS -ErrorAction SilentlyContinue

    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
    $evidence = Join-Path $env:USERPROFILE (
        'ControlPlus-Backups\OwnerModules-' + $stamp + '-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $evidence -ErrorAction Stop | Out-Null
    Write-Host ('EVIDENCE=' + $evidence)
    if (!$PublishedApiDirectory) {
        $publish = Join-Path $evidence 'api-bin'
        Invoke-Checked $dotnet @('publish',$apiProject,'-c','Release','-o',$publish,
            '-m:1','/p:BuildInParallel=false','/warnaserror') `
            (Join-Path $evidence 'publish.out') (Join-Path $evidence 'publish.err') 'Publicación'
        $migrationWork = Join-Path $repo 'ControlPlus.Api'
        $migrationProgram = $dotnet
        $migrationArguments = @((Join-Path $publish 'ControlPlus.Api.dll'))
    }

    $psql = Join-Path $pgBin 'psql.exe'
    $lookup = Join-Path $evidence 'identify.sql'
    @'
\set ON_ERROR_STOP on
SELECT CASE WHEN EXISTS(SELECT FROM pg_database WHERE datname='controlplus_candidata') THEN 'candidate' ELSE 'single' END;
'@ | Set-Content -LiteralPath $lookup -Encoding ASCII
    $pair = Join-Path $evidence 'identify.txt'
    $maintenance = @('-X','-w','-h','127.0.0.1','-p','5432','-U','postgres','-d','postgres','-Atq')
    Invoke-Checked $psql ($maintenance + @('-f',$lookup)) $pair (Join-Path $evidence 'identify.err') 'Identificar bases'
    $mode = (Get-Content $pair -Raw).Trim()
    $databases = @('controlplus')
    if ($mode -eq 'candidate') {
        "SELECT count(*) FROM controlplus_recuperacion.destino WHERE unico AND operacion='controlplus' AND candidata='controlplus_candidata';" | Set-Content -LiteralPath $lookup -Encoding ASCII
        Invoke-Checked $psql ($maintenance + @('-v','ON_ERROR_STOP=1','-f',$lookup)) $pair (Join-Path $evidence 'pair.err') 'Verificar par registrado'
        if ((Get-Content $pair -Raw).Trim() -cne '1') { throw 'La candidata no corresponde a la instalación registrada.' }
        $databases = @('controlplus_candidata','controlplus')
    } elseif ($mode -cne 'single') { throw 'Estado inesperado de recuperación.' }
    foreach ($database in $databases) {
        $stageDirectory = Join-Path $evidence $database
        New-Item -ItemType Directory -Path $stageDirectory | Out-Null
        $psqlArgs = @('-X','-w','-h','127.0.0.1','-p','5432','-U','postgres',
            '-d',$database,'-A','-t')
        $pre = Join-Path $stageDirectory 'preflight.txt'
        Invoke-Checked $psql ($psqlArgs + @('-f',$preflight)) $pre `
            (Join-Path $stageDirectory 'preflight.err') 'Preflight'
        $preLines = @(Get-Content -LiteralPath $pre)
        if ($database -eq 'controlplus_candidata' -and $preLines -ccontains 'history|INVALID') {
            $post = Join-Path $stageDirectory 'existing-postflight.txt'
            Invoke-Checked $psql ($psqlArgs + @('-f',$postflight)) $post (Join-Path $stageDirectory 'existing-postflight.err') 'Verificar candidata ya migrada'
            $lines = @(Get-Content -LiteralPath $post)
            if ($lines -ccontains "history|40|$target" -and $lines -ccontains 'schema|OK') { continue }
        }
        if ($preLines -cnotcontains "history|39|$previous" -or
            $preLines -cnotcontains 'clients|0' -or
            $preLines -cnotcontains 'schema|PENDING' -or
            $preLines -cnotcontains 'OWNER_MODULES_PREFLIGHT_OK') {
            throw 'El preflight no acreditó el estado exacto esperado.'
        }
        # Huellas de créditos, apartados e instalaciones: idénticas después de activar.
        $fingerprint = @($preLines | Where-Object { $_ -match '^(credits|layaways|installations)\|' })
        if ($fingerprint.Count -ne 3) { throw 'Faltan huellas iniciales.' }

        $dump = Join-Path $stageDirectory 'controlplus-before.dump'
        Invoke-Checked (Join-Path $pgBin 'pg_dump.exe') @('-w','-h','127.0.0.1',
            '-p','5432','-U','postgres','-d',$database,'-Fc','-f',$dump) `
            (Join-Path $stageDirectory 'backup.out') (Join-Path $stageDirectory 'backup.err') 'Respaldo'
        Invoke-Checked (Join-Path $pgBin 'pg_restore.exe') @('--file','NUL',$dump) `
            (Join-Path $stageDirectory 'verify.out') (Join-Path $stageDirectory 'verify.err') 'Verificación del respaldo'
        $backupHash = (Get-FileHash -LiteralPath $dump -Algorithm SHA256).Hash
        Write-Host ('BACKUP_SHA256=' + $backupHash)

        $preAfter = Join-Path $stageDirectory 'preflight-after-backup.txt'
        Invoke-Checked $psql ($psqlArgs + @('-f',$preflight)) $preAfter `
            (Join-Path $stageDirectory 'preflight-after-backup.err') 'Preflight posterior al respaldo'
        $preAfterLines = @(Get-Content -LiteralPath $preAfter)
        if ($preAfterLines -cnotcontains "history|39|$previous" -or
            $preAfterLines -cnotcontains 'clients|0' -or
            $preAfterLines -cnotcontains 'schema|PENDING' -or
            @($fingerprint | Where-Object { $preAfterLines -cnotcontains $_ }).Count -ne 0) {
            throw 'La base cambió durante el respaldo.'
        }

        $builder.set_Item('Database', $database)
        $verifiedConnection = [System.Data.Common.DbConnectionStringBuilder]::new()
        $verifiedConnection.set_ConnectionString($builder.get_ConnectionString())
        if ($verifiedConnection.get_Item('Database') -cne $database) {
            throw 'La conexión del migrador no coincide con la base comprobada.'
        }
        $env:ConnectionStrings__ControlPlusDb = $verifiedConnection.get_ConnectionString()
        $env:CONTROLPLUS_MIGRATIONS_ENABLED = 'true'
        $env:DOTNET_ENVIRONMENT = 'Development'
        $env:ASPNETCORE_ENVIRONMENT = 'Development'
        Invoke-Checked $migrationProgram ($migrationArguments + @('--migrate-to',$target)) `
            (Join-Path $stageDirectory 'migration.out') (Join-Path $stageDirectory 'migration.err') `
            'Migración' $migrationWork
        if ((Get-Content -LiteralPath (Join-Path $stageDirectory 'migration.out') -Raw) -notlike
            "*Migration target '$target' applied successfully.*") {
            throw 'El migrador no confirmó el objetivo.'
        }

        Remove-Item Env:PGOPTIONS -ErrorAction SilentlyContinue
        $post = Join-Path $stageDirectory 'postflight.txt'
        Invoke-Checked $psql ($psqlArgs + @('-f',$postflight)) $post `
            (Join-Path $stageDirectory 'postflight.err') 'Postflight'
        $postLines = @(Get-Content -LiteralPath $post)
        if ($postLines -cnotcontains "history|40|$target" -or
            $postLines -cnotcontains 'schema|OK' -or
            @($fingerprint | Where-Object { $postLines -cnotcontains $_ }).Count -ne 0 -or
            $postLines -cnotcontains 'OWNER_MODULES_POSTFLIGHT_OK') {
            throw 'El postflight no acreditó historia, función y conservación de créditos, apartados e instalaciones.'
        }
    }
    [ordered]@{status='OWNER_MODULES_ACTIVATION_OK';target=$target;
        historyBefore=39;historyAfter=40;backup=$dump;backupSha256=$backupHash;
        utc=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json |
        Set-Content -LiteralPath (Join-Path $evidence 'result.json') -Encoding UTF8
    Write-Host ('OWNER_MODULES_ACTIVATION_OK; evidence=' + $evidence)
}
finally {
    foreach ($name in $saved.Keys) {
        [Environment]::SetEnvironmentVariable($name,$saved[$name],'Process')
    }
    $password = $null
    $connectionString = $null
    if ($builder) { $builder.Clear() }
    if ($verifiedConnection) { $verifiedConnection.Clear() }
    if ($securePassword) { $securePassword.Dispose() }
}
