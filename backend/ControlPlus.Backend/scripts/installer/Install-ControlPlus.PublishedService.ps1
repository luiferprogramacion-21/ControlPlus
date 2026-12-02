#requires -Version 5.1
# Solo define funciones. Cargar este archivo no instala ni cambia ningún servicio.

function Test-ControlPlusPublishedAdministrator {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return $false }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    finally { $identity.Dispose() }
}

function Assert-ControlPlusPublishedConfiguration {
    param([Parameter(Mandatory = $true)][string]$ConfigurationPath)
    $expected = [IO.Path]::GetFullPath((Join-Path $env:ProgramData 'ControlPlus\api-secrets.json'))
    $resolved = [IO.Path]::GetFullPath($ConfigurationPath)
    if (-not [string]::Equals($expected, $resolved, [StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
        throw 'La configuración privada no está en la ubicación protegida de ControlPlus.'
    }
    if (((Get-Item -LiteralPath $resolved -Force -ErrorAction Stop).Attributes -band
        [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'La configuración privada no puede ser un enlace.'
    }
    if (((Get-Item -LiteralPath (Split-Path -Parent $resolved) -Force -ErrorAction Stop).Attributes -band
        [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'La carpeta de configuración privada no puede ser un enlace.'
    }
    $acl = Get-Acl -LiteralPath $resolved -ErrorAction Stop
    if (-not $acl.AreAccessRulesProtected) {
        throw 'La configuración privada debe tener permisos propios restringidos.'
    }
    $required = @('S-1-5-18', 'S-1-5-32-544')
    $fullAccess = @{}
    foreach ($rule in $acl.Access) {
        if ($rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { continue }
        $sid = $rule.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value
        if ($sid -notin $required) {
            throw 'La configuración privada concede acceso a una cuenta no autorizada.'
        }
        if (($rule.FileSystemRights -band [Security.AccessControl.FileSystemRights]::FullControl) -eq
            [Security.AccessControl.FileSystemRights]::FullControl) { $fullAccess[$sid] = $true }
    }
    foreach ($sid in $required) {
        if (-not $fullAccess.ContainsKey($sid)) {
            throw 'Faltan los permisos del sistema o de Administradores en la configuración privada.'
        }
    }
}

function Wait-ControlPlusPublishedHttp {
    param([Parameter(Mandatory = $true)][string]$Path, [int]$Seconds = 90)
    $deadline = [DateTime]::UtcNow.AddSeconds($Seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try {
            $response = Invoke-WebRequest -Uri ('http://localhost:5000' + $Path) -UseBasicParsing -TimeoutSec 5
            if ($response.StatusCode -eq 200) { return $response }
        }
        catch { }
        Start-Sleep -Seconds 2
    }
    throw 'El servicio instalado no respondió. Revise el Visor de eventos, origen ControlPlus.'
}

function Install-ControlPlusPublishedService {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$SourceDirectory,
        [Parameter(Mandatory = $true)][string]$InstallDirectory,
        [Parameter(Mandatory = $true)][string]$ConfigurationPath
    )
    $ErrorActionPreference = 'Stop'
    if (-not (Test-ControlPlusPublishedAdministrator)) {
        throw 'La instalación del servicio requiere Windows y permisos de Administrador.'
    }
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) {
        throw 'Este paquete requiere Windows y PowerShell de 64 bits.'
    }
    $expectedInstall = [IO.Path]::GetFullPath((Join-Path $env:ProgramFiles 'ControlPlus\api'))
    $install = [IO.Path]::GetFullPath($InstallDirectory)
    if (-not [string]::Equals($expectedInstall, $install, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'La carpeta de instalación no es la ubicación autorizada de ControlPlus.'
    }
    if (Get-Service -Name 'ControlPlus' -ErrorAction SilentlyContinue) {
        throw 'Ya existe el servicio ControlPlus. Este instalador solo admite instalaciones nuevas.'
    }
    if (Test-Path -LiteralPath $install) {
        $target = Get-Item -LiteralPath $install -Force
        if (-not $target.PSIsContainer -or
            ($target.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            @(Get-ChildItem -LiteralPath $install -Force).Count -gt 0) {
            throw 'La carpeta de ControlPlus ya contiene archivos. No se reemplazará.'
        }
    }
    $parent = Split-Path -Parent $install
    if ((Test-Path -LiteralPath $parent) -and
        ((Get-Item -LiteralPath $parent -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'La carpeta de ControlPlus no puede ser un enlace.'
    }
    Assert-ControlPlusPublishedConfiguration -ConfigurationPath $ConfigurationPath
    $source = (Resolve-Path -LiteralPath $SourceDirectory -ErrorAction Stop).ProviderPath
    if (((Get-Item -LiteralPath $source -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'La carpeta del paquete no puede ser un enlace.'
    }
    foreach ($file in @('ControlPlus.Api.exe', 'coreclr.dll', 'hostfxr.dll', 'wwwroot\index.html', 'wwwroot\controlplus.ico')) {
        if (-not (Test-Path -LiteralPath (Join-Path $source $file) -PathType Leaf)) {
            throw 'El paquete no contiene todos los archivos de la aplicación para Windows.'
        }
    }
    if (@(Get-ChildItem -LiteralPath $source -Recurse -Force | Where-Object {
        ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
    }).Count -gt 0) { throw 'El paquete no admite enlaces en sus archivos.' }
    $postgres = Get-Service -Name 'postgresql-x64-18' -ErrorAction SilentlyContinue
    if (-not $postgres -or $postgres.Status -ne 'Running') {
        throw 'El servicio PostgreSQL 18 debe estar en ejecución antes de instalar ControlPlus.'
    }
    if (@(Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue).Count -gt 0) {
        throw 'El puerto 5000 está ocupado. No se modificó el servicio existente.'
    }

    try {
        # Solo se copian archivos en un destino que se acaba de comprobar vacío. No se usa /MIR ni se borra nada.
        New-Item -ItemType Directory -Path $install -Force | Out-Null
        foreach ($entry in Get-ChildItem -LiteralPath $source -Force) {
            Copy-Item -LiteralPath $entry.FullName -Destination $install -Recurse -ErrorAction Stop
        }
        $executable = Join-Path $install 'ControlPlus.Api.exe'
        New-Service -Name 'ControlPlus' -DisplayName 'ControlPlus' -BinaryPathName ('"' + $executable + '"') `
            -Description 'ControlPlus POS: API, pantalla y respaldos automáticos.' `
            -StartupType Automatic -DependsOn $postgres.Name | Out-Null
        $serviceControl = Join-Path $env:SystemRoot 'System32\sc.exe'
        & $serviceControl failure ControlPlus reset= 86400 actions= restart/10000/restart/10000/restart/60000 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'No se pudo configurar el reinicio automático del servicio.' }
        # La misma espera de recuperación de PostgreSQL usada por el instalador de desarrollo.
        $pgRegistry = 'HKLM:\SYSTEM\CurrentControlSet\Services\postgresql-x64-18'
        $pgImage = (Get-ItemProperty -LiteralPath $pgRegistry -Name ImagePath).ImagePath
        if ($pgImage -match '(?i)PostgreSQL\\18\\.*pg_ctl\.exe"?\s+runservice' -and
            $pgImage -notmatch '\s-t\s+600(\s|$)') {
            if ($pgImage -match '\s-t\s+\d+') { $pgImage = $pgImage -replace '\s-t\s+\d+', ' -t 600' }
            else { $pgImage += ' -t 600' }
            Set-ItemProperty -LiteralPath $pgRegistry -Name ImagePath -Value $pgImage
        }
        Start-Service -Name 'ControlPlus'
        Wait-ControlPlusPublishedHttp -Path '/api/health' -Seconds 90 | Out-Null
        Wait-ControlPlusPublishedHttp -Path '/api/health/database' -Seconds 30 | Out-Null
        $screen = Wait-ControlPlusPublishedHttp -Path '/' -Seconds 30
        if ($screen.Content -notmatch '<html') { throw 'La pantalla instalada no respondió correctamente.' }

        $edgePolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
        New-Item -Path $edgePolicy -Force | Out-Null
        New-ItemProperty -Path $edgePolicy -Name 'PasswordManagerEnabled' -PropertyType DWord -Value 0 -Force | Out-Null
        $iconSource = Join-Path $install 'wwwroot\controlplus.ico'
        $iconHash = (Get-FileHash -LiteralPath $iconSource -Algorithm SHA256).Hash
        # El acceso común debe poder leer el ícono con una cuenta Windows normal. ProgramData conserva
        # exclusivamente configuración privada (SYSTEM y Administradores); Program Files ya permite lectura.
        $iconFile = Join-Path $install ('controlplus-' + $iconHash.Substring(0, 8).ToLowerInvariant() + '.ico')
        if (Test-Path -LiteralPath $iconFile) {
            if ((Get-FileHash -LiteralPath $iconFile -Algorithm SHA256).Hash -ne $iconHash) {
                throw 'Ya existe un archivo de ícono diferente en la carpeta de la aplicación.'
            }
        }
        else { Copy-Item -LiteralPath $iconSource -Destination $iconFile }
        $edge = $null
        foreach ($key in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe')) {
            $entry = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
            $candidate = $null
            if ($entry -and $entry.PSObject.Properties['(default)']) { $candidate = $entry.'(default)' }
            if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { $edge = $candidate; break }
        }
        if (-not $edge) {
            $candidate = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { $edge = $candidate }
        }
        $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
        $extension = $(if ($edge) { '.lnk' } else { '.url' })
        $shortcut = Join-Path $desktop ('ControlPlus' + $extension)
        if (Test-Path -LiteralPath $shortcut) {
            # Un acceso que ya estaba en el equipo no se reemplaza, aunque el servicio todavía no existiera.
            $shortcut = Join-Path $desktop ('ControlPlus nuevo-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + $extension)
        }
        if ($edge) {
            $shell = New-Object -ComObject WScript.Shell
            $link = $null
            try {
                $link = $shell.CreateShortcut($shortcut)
                try {
                    $link.TargetPath = $edge
                    $link.Arguments = '--app=http://localhost:5000/'
                    $link.WorkingDirectory = Split-Path -Parent $edge
                    $link.IconLocation = "$iconFile,0"
                    $link.Description = 'ControlPlus, punto de venta'
                    $link.Save()
                }
                finally { if ($null -ne $link) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($link) } }
            }
            finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
        }
        else {
            [IO.File]::WriteAllText($shortcut,
                "[InternetShortcut]`r`nURL=http://localhost:5000/`r`nIconFile=$iconFile`r`nIconIndex=0`r`n",
                (New-Object Text.UTF8Encoding($false)))
        }
        return 'http://localhost:5000'
    }
    catch {
        # No se borran el servicio, la carpeta ni la base en un fallo: la evidencia queda para el técnico.
        throw 'No se completó la instalación del servicio. Se conservaron sus archivos; revise el registro de instalación y el Visor de eventos.'
    }
}
