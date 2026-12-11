#requires -Version 5.1
#requires -RunAsAdministrator
<#
.SYNOPSIS
    Instala o actualiza ControlPlus como servicio de Windows que arranca solo con el equipo.

.DESCRIPTION
    1. Comprueba que PostgreSQL esté corriendo y que el puerto 5000 no lo use una API iniciada con "dotnet run".
    2. Lee la configuración privada de la API (User Secrets del usuario que ejecuta el script).
    3. Compila la pantalla (Angular, producción) y publica la API con la pantalla dentro (wwwroot).
    4. Escribe la configuración en C:\ProgramData\ControlPlus\api-secrets.json, legible solo por SYSTEM y Administradores.
    5. Crea (o actualiza) el servicio "ControlPlus": cuenta del sistema, inicio automático (sin retraso), depende de
       PostgreSQL y se reinicia solo si falla.
    6. Comprueba http://localhost:5000 (salud, base de datos y pantalla) y crea el acceso directo del escritorio.
    No aplica migraciones ni modifica la base de datos. Ejecutar en PowerShell como Administrador.
#>
[CmdletBinding()]
param(
    # Reutiliza la compilación de la pantalla existente en frontend\dist (más rápido; solo si no cambió el frontend).
    [switch]$SkipFrontendBuild
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$apiProject = Join-Path $repo 'ControlPlus.Api\ControlPlus.Api.csproj'
$frontend = Join-Path $repo 'frontend'
$dotnet = 'C:\Program Files\dotnet\dotnet.exe'
$serviceName = 'ControlPlus'
$installDir = Join-Path $env:ProgramFiles 'ControlPlus\api'
$dataDir = Join-Path $env:ProgramData 'ControlPlus'
$secretsFile = Join-Path $dataDir 'api-secrets.json'
$url = 'http://localhost:5000'
$stage = $null

function Wait-Http([string]$Path, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $response = Invoke-WebRequest -Uri ($url + $Path) -UseBasicParsing -TimeoutSec 5
            if ($response.StatusCode -eq 200) { return $response }
        }
        catch { Start-Sleep -Seconds 2 }
    }
    throw "No respondió $Path en $Seconds segundos. Revise el Visor de eventos (Registros de Windows > Aplicación, origen ControlPlus)."
}

try {
    foreach ($file in @($dotnet, $apiProject)) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Falta un archivo requerido: $file" }
    }

    # 1. PostgreSQL y puerto 5000
    $postgres = Get-Service -Name 'postgresql*' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $postgres) { throw 'No se encontró el servicio de PostgreSQL.' }
    if ($postgres.Status -ne 'Running') {
        $portOpen = @(Get-NetTCPConnection -LocalPort 5432 -State Listen -ErrorAction SilentlyContinue).Count -gt 0
        if ($portOpen) {
            # PostgreSQL atiende, pero Windows no lo reconoce como servicio en marcha: ControlPlus depende de ese servicio
            # y al arrancar intentaría iniciar otro PostgreSQL, que fallaría.
            throw ("PostgreSQL atiende en el puerto 5432, pero el servicio $($postgres.Name) figura detenido. Reinícielo a través del servicio y vuelva a ejecutar:`n" +
                "  & 'C:\Program Files\PostgreSQL\18\bin\pg_ctl.exe' stop -D 'C:\Program Files\PostgreSQL\18\data' -m fast`n" +
                "  Start-Service $($postgres.Name)")
        }
        throw "El servicio $($postgres.Name) no está corriendo. Inícielo con Start-Service $($postgres.Name) y vuelva a intentar."
    }
    # Espera de arranque de PostgreSQL de 10 minutos: con los 60 segundos predeterminados, una recuperación tras un
    # apagado brusco lo deja marcado como fallido aunque termine de iniciar, y ControlPlus (que depende de él) no arranca.
    $pgRegistry = "HKLM:\SYSTEM\CurrentControlSet\Services\$($postgres.Name)"
    $pgImage = (Get-ItemProperty -LiteralPath $pgRegistry -Name ImagePath).ImagePath
    if ($pgImage -match 'pg_ctl\.exe"?\s+runservice' -and $pgImage -notmatch '\s-t\s+600(\s|$)') {
        if ($pgImage -match '\s-t\s+\d+') { $pgImage = $pgImage -replace '\s-t\s+\d+', ' -t 600' } else { $pgImage = $pgImage + ' -t 600' }
        Set-ItemProperty -LiteralPath $pgRegistry -Name ImagePath -Value $pgImage
        Write-Host 'Espera de arranque del servicio de PostgreSQL ampliada a 10 minutos.'
    }
    $existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    $servicePid = 0
    if ($existing) { $servicePid = (Get-CimInstance Win32_Service -Filter "Name='$serviceName'").ProcessId }
    $listeners = @(Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.OwningProcess -ne $servicePid })
    if ($listeners.Count -gt 0) {
        throw 'El puerto 5000 lo usa otra API (por ejemplo una iniciada con dotnet run). Deténgala con Ctrl + C y vuelva a ejecutar.'
    }

    # 2. Configuración privada (User Secrets de este usuario)
    $lines = @(& $dotnet user-secrets list --project $apiProject)
    if ($LASTEXITCODE -ne 0) { throw 'No se pudieron leer los User Secrets de la API.' }
    $settings = [ordered]@{}
    foreach ($line in $lines) {
        $parts = $line -split ' = ', 2
        if ($parts.Count -eq 2) { $settings[$parts[0].Trim()] = $parts[1] }
    }
    foreach ($required in @('ConnectionStrings:ControlPlusDb', 'Jwt:SigningKey', 'Installation:MasterKey')) {
        if (-not $settings.Contains($required)) {
            throw "Falta $required en los User Secrets. Ejecute este script con el mismo usuario de Windows que usa para desarrollar (Ejecutar como administrador)."
        }
    }
    $settings['Urls'] = $url
    $tree = @{}
    foreach ($key in $settings.Keys) {
        $node = $tree
        $parts = $key -split ':'
        for ($i = 0; $i -lt $parts.Count - 1; $i++) {
            if (-not $node.ContainsKey($parts[$i])) { $node[$parts[$i]] = @{} }
            $node = $node[$parts[$i]]
        }
        $node[$parts[-1]] = $settings[$key]
    }

    # 3. Pantalla y API
    if (-not $SkipFrontendBuild) {
        Push-Location $frontend
        try {
            & npm.cmd run build
            if ($LASTEXITCODE -ne 0) { throw 'La compilación de la pantalla falló.' }
        }
        finally { Pop-Location }
    }
    $frontendBuild = Join-Path $frontend 'dist\controlplus-frontend\browser'
    if (-not (Test-Path -LiteralPath (Join-Path $frontendBuild 'index.html'))) { throw "No se encontró la pantalla compilada en $frontendBuild." }

    $stage = Join-Path $env:TEMP ('controlplus-publish-' + [guid]::NewGuid().ToString('N'))
    & $dotnet publish $apiProject -c Release -o $stage -m:1 /p:BuildInParallel=false /warnaserror --nologo
    if ($LASTEXITCODE -ne 0) { throw 'La publicación de la API falló.' }
    $webRoot = Join-Path $stage 'wwwroot'
    New-Item -ItemType Directory -Path $webRoot -Force | Out-Null
    Copy-Item -Path (Join-Path $frontendBuild '*') -Destination $webRoot -Recurse -Force -ErrorAction Stop
    if (-not (Test-Path -LiteralPath (Join-Path $webRoot 'index.html'))) { throw 'La pantalla no quedó dentro de la publicación.' }

    # 4. Configuración protegida
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $temporary = $secretsFile + '.nuevo'
    if (Test-Path -LiteralPath $secretsFile) {
        $existingRecovery = (Get-Content -LiteralPath $secretsFile -Raw -Encoding UTF8 | ConvertFrom-Json).ConnectionStrings.ControlPlusRecovery
        if ($existingRecovery) { $tree.ConnectionStrings.ControlPlusRecovery = $existingRecovery }
        $existingRecovery = $null
    }
    [IO.File]::WriteAllText($temporary, ($tree | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
    & icacls.exe $temporary /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'No se pudieron restringir los permisos del archivo de configuración.' }
    Move-Item -LiteralPath $temporary -Destination $secretsFile -Force
    $settings = $null; $tree = $null

    # 5. Servicio
    if ($existing -and $existing.Status -ne 'Stopped') {
        Stop-Service -Name $serviceName -Force
        (Get-Service -Name $serviceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
    }
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    & robocopy.exe $stage $installDir /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "No se pudieron copiar los archivos de la API (robocopy $LASTEXITCODE)." }

    $exe = Join-Path $installDir 'ControlPlus.Api.exe'
    if (-not $existing) {
        New-Service -Name $serviceName -DisplayName 'ControlPlus' -BinaryPathName ('"' + $exe + '"') `
            -Description 'ControlPlus POS: API, pantalla y respaldos automáticos.' `
            -StartupType Automatic -DependsOn $postgres.Name | Out-Null
    }
    # Sin retraso: la dependencia de PostgreSQL ya garantiza el orden (decisión del 16 de noviembre de 2026).
    & sc.exe config $serviceName start= auto | Out-Null
    & sc.exe failure $serviceName reset= 86400 actions= restart/10000/restart/10000/restart/60000 | Out-Null
    Start-Service -Name $serviceName

    # 6. Comprobaciones y acceso directo
    Wait-Http '/api/health' 90 | Out-Null
    Wait-Http '/api/health/database' 30 | Out-Null
    $screen = Wait-Http '/' 30
    if ($screen.Content -notmatch '<html') { throw 'La pantalla no respondió como HTML.' }

    # ControlPlus corre en un equipo compartido de la tienda: Edge no debe ofrecer ni guardar las contraseñas
    # del sistema. La directiva de equipo se vuelve a escribir en cada instalación para que la operación sea
    # idempotente y para corregir cualquier valor anterior.
    $edgePolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    New-Item -Path $edgePolicy -Force | Out-Null
    New-ItemProperty -Path $edgePolicy -Name 'PasswordManagerEnabled' -PropertyType DWord -Value 0 -Force | Out-Null

    # Escritorio común de todos los usuarios: no depende de redirecciones de OneDrive del escritorio personal.
    # El ícono se copia a ProgramData para que el acceso no dependa de la carpeta que se reemplaza al actualizar.
    # El nombre lleva la huella del ícono (20 de noviembre de 2026): Windows guarda en caché los íconos por ruta, así
    # que con el mismo nombre seguía mostrando el anterior después de actualizar.
    $iconSource = Join-Path $installDir 'wwwroot\controlplus.ico'
    $iconHash = (Get-FileHash -LiteralPath $iconSource -Algorithm SHA256).Hash.Substring(0, 8).ToLowerInvariant()
    $iconFile = Join-Path $dataDir "controlplus-$iconHash.ico"
    Copy-Item -LiteralPath $iconSource -Destination $iconFile -Force
    Get-ChildItem -LiteralPath $dataDir -Filter 'controlplus*.ico' -File |
        Where-Object { $_.FullName -ne $iconFile } | Remove-Item -Force -ErrorAction SilentlyContinue
    $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
    $urlShortcut = Join-Path $desktop 'ControlPlus.url'
    # Abrir como un programa (decisión del 19 de noviembre de 2026): con Microsoft Edge el acceso abre ControlPlus
    # en su propia ventana (modo aplicación), sin pestañas ni barra de direcciones y con su ícono en la barra de
    # tareas. Sin Edge se conserva el acceso web de siempre.
    $edge = $null
    foreach ($key in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe') {
        $candidate = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).'(default)'
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { $edge = $candidate; break }
    }
    if (-not $edge) {
        $candidate = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'
        if (Test-Path -LiteralPath $candidate) { $edge = $candidate }
    }
    if ($edge) {
        $linkShortcut = Join-Path $desktop 'ControlPlus.lnk'
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut($linkShortcut)
        $link.TargetPath = $edge
        $link.Arguments = "--app=$url/"
        $link.WorkingDirectory = Split-Path -Parent $edge
        $link.IconLocation = "$iconFile,0"
        $link.Description = 'ControlPlus, punto de venta'
        $link.Save()
        if (Test-Path -LiteralPath $urlShortcut) { Remove-Item -LiteralPath $urlShortcut -Force }
        # Acceso web antiguo en el escritorio personal (instalaciones del 15 de noviembre de 2026): abre el navegador
        # predeterminado, que no recibe la directiva de Edge ni el modo aplicación. Solo se quita si apunta a ControlPlus.
        $personalUrl = Join-Path ([Environment]::GetFolderPath('Desktop')) 'ControlPlus.url'
        if ((Test-Path -LiteralPath $personalUrl) -and
            ((Get-Content -LiteralPath $personalUrl -Raw) -match '(?m)^URL=http://(localhost|127\.0\.0\.1):\d+/?\s*$')) {
            Remove-Item -LiteralPath $personalUrl -Force
        }
    }
    else {
        [IO.File]::WriteAllText($urlShortcut, "[InternetShortcut]`r`nURL=$url/`r`nIconFile=$iconFile`r`nIconIndex=0`r`n", (New-Object Text.UTF8Encoding($false)))
    }

    # Refresca la caché de íconos del escritorio para que el acceso muestre el ícono nuevo sin reiniciar.
    $iconRefresh = Join-Path $env:SystemRoot 'System32\ie4uinit.exe'
    if (Test-Path -LiteralPath $iconRefresh) { Start-Process -FilePath $iconRefresh -ArgumentList '-show' -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue }

    Write-Host 'CONTROLPLUS_SERVICE_OK'
    Write-Host "ControlPlus corre como servicio y abre en $url (acceso directo en el escritorio)."
    Write-Host 'Para programar: detenga el servicio (Stop-Service ControlPlus) antes de usar dotnet run.'
}
finally {
    if ($stage -and (Test-Path -LiteralPath $stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    $temporaryFile = $secretsFile + '.nuevo'
    if (Test-Path -LiteralPath $temporaryFile) { Remove-Item -LiteralPath $temporaryFile -Force -ErrorAction SilentlyContinue }
}
