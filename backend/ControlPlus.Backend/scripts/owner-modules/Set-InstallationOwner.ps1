#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Abre PowerShell de 64 bits como Administrador.' }
$key = 'HKLM:\SOFTWARE\ControlPlus'
if (Get-ItemPropertyValue -LiteralPath $key -Name OwnerUserId -ErrorAction SilentlyContinue) {
    throw 'La instalación ya tiene un propietario vinculado.'
}
$service = Get-CimInstance Win32_Service -Filter "Name='ControlPlus'"
$listeners = @(Get-NetTCPConnection -LocalPort 5000 -State Listen)
if (!$service -or $service.State -ne 'Running' -or !$listeners.Count -or
    @($listeners | Where-Object OwningProcess -ne $service.ProcessId).Count) {
    throw 'Inicia el servicio instalado de ControlPlus en el puerto 5000.'
}
$user = Read-Host 'Tu usuario Administrador de ControlPlus'
$credential = Get-Credential -UserName $user -Message 'Confirma la cuenta personal que vas a vincular como propietaria'
try {
    $body = @{ userName = $credential.UserName; password = $credential.GetNetworkCredential().Password } | ConvertTo-Json -Compress
    $login = Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:5000/api/auth/login' -MaximumRedirection 0 -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body))
    if ($login.passwordChangeRequired -or $login.user.roles -notcontains 'ADMINISTRADOR') {
        throw 'Se requiere una cuenta Administrador vigente con contraseña definitiva.'
    }
    $id = [guid]::Parse([string]$login.user.id)
    if ((Read-Host ("Para vincular la cuenta {0}, escribe su nombre de usuario" -f $login.user.userName)) -cne $login.user.userName) {
        throw 'Se canceló la vinculación.'
    }
    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key | Out-Null }
    New-ItemProperty -LiteralPath $key -Name OwnerUserId -PropertyType String -Value $id.ToString() | Out-Null
    Write-Host 'Cuenta vinculada. Reinicia el servicio en una pausa de la tienda y entra en Administración.'
}
finally { $body = $null; $credential = $null; $login = $null }
