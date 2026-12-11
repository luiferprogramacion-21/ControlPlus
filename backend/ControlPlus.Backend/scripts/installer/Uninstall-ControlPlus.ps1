#requires -Version 5.1
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
try {
    $api=[IO.Path]::GetFullPath((Join-Path $env:ProgramFiles 'ControlPlus\api'))
    if ($PSScriptRoot -ine $api) {throw 'Abre la desinstalación desde Aplicaciones instaladas de Windows.'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $admin=(New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $admin) {
        Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Verb RunAs -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -File "'+$PSCommandPath+'"') -Wait
        return
    }
    if ([Windows.MessageBox]::Show('¿Quitar la aplicación y su servicio? Se conservarán PostgreSQL, los datos del negocio, la configuración y los respaldos.','Desinstalar ControlPlus','YesNo','Question','No') -ne 'Yes') {return}
    foreach ($path in @($api,(Split-Path -Parent $api))) {
        if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Revisa la ubicación instalada antes de desinstalar.'}
    }
    if (@(Get-ChildItem -LiteralPath $api -Recurse -Force -Attributes ReparsePoint).Count) {throw 'La carpeta instalada contiene enlaces. Revisa su contenido antes de desinstalar.'}
    $service=Get-CimInstance Win32_Service -Filter "Name='ControlPlus'"
    if ($service -and $service.PathName.Trim('"') -ine (Join-Path $api 'ControlPlus.Api.exe')) {throw 'El servicio tiene una ubicación diferente de la instalación seleccionada.'}
    Set-Location $env:SystemRoot
    & (Join-Path $api 'Uninstall-ControlPlusService.ps1') -RemoveFiles
    $desktop=[Environment]::GetFolderPath('CommonDesktopDirectory')
    $shell=New-Object -ComObject WScript.Shell
    foreach ($link in Get-ChildItem -LiteralPath $desktop -Filter 'ControlPlus*.lnk' -File) {
        $shortcut=$shell.CreateShortcut($link.FullName)
        if ($shortcut.Arguments -ceq '--app=http://localhost:5000/' -and $shortcut.IconLocation.StartsWith($api+'\',[StringComparison]::OrdinalIgnoreCase)) {Remove-Item -LiteralPath $link.FullName}
    }
    foreach ($link in Get-ChildItem -LiteralPath $desktop -Filter 'ControlPlus*.url' -File) {
        $lines=@(Get-Content -LiteralPath $link.FullName)
        if ($lines -contains 'URL=http://localhost:5000/' -and @($lines | Where-Object {$_.StartsWith('IconFile='+$api+'\',[StringComparison]::OrdinalIgnoreCase)}).Count) {Remove-Item -LiteralPath $link.FullName}
    }
    Remove-Item -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ControlPlus' -ErrorAction SilentlyContinue
    [Windows.MessageBox]::Show('ControlPlus se desinstaló. Los datos y las copias se conservaron.','ControlPlus') | Out-Null
}
catch { [Windows.MessageBox]::Show($_.Exception.Message,'Desinstalar ControlPlus','OK','Error') | Out-Null; exit 1 }
