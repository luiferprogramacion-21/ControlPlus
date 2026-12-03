#requires -Version 5.1
[CmdletBinding()]
param([switch]$Configure)

function Set-ControlPlusBrowserPolicy {
    $policyPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    New-Item -Path $policyPath -Force -ErrorAction Stop | Out-Null
    New-ItemProperty -Path $policyPath -Name 'PasswordManagerEnabled' -PropertyType DWord -Value 0 -Force -ErrorAction Stop | Out-Null
    $setting = Get-ItemProperty -LiteralPath $policyPath -Name PasswordManagerEnabled -ErrorAction Stop
    if ($setting.PasswordManagerEnabled -ne 0) { throw 'No se pudo desactivar el guardado de contraseñas en Edge.' }
}

function Get-ControlPlusEdgePath {
    foreach ($candidate in @(
        (Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'))) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    foreach ($key in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe')) {
        $entry = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        if ($entry -and $entry.PSObject.Properties['(default)'] -and
            (Test-Path -LiteralPath $entry.'(default)' -PathType Leaf)) { return $entry.'(default)' }
    }
    throw 'Microsoft Edge no está instalado. Instálelo antes de preparar ControlPlus.'
}

function Open-ControlPlusBrowser {
    $edge = Get-ControlPlusEdgePath
    Start-Process -FilePath $edge -ArgumentList '--app=http://localhost:5000/' | Out-Null
}

if ($Configure) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try { $administrator = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    finally { $identity.Dispose() }
    if (-not $administrator) { throw 'Ejecute esta configuración como Administrador de Windows.' }
    $null = Get-ControlPlusEdgePath
    Set-ControlPlusBrowserPolicy
    Write-Output 'CONTROLPLUS_BROWSER_OK'
}
