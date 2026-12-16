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
Add-Type -AssemblyName PresentationFramework
[xml]$layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="ControlPlus · Vincular propietario" Width="440" SizeToContent="Height"
        WindowStartupLocation="CenterScreen" ResizeMode="NoResize" FontFamily="Segoe UI">
    <StackPanel Margin="24">
        <TextBlock Text="Vincular cuenta del propietario" FontSize="22" FontWeight="SemiBold" Foreground="#24354A"/>
        <TextBlock Margin="0,8,0,16" TextWrapping="Wrap" Text="Escribe el usuario y la contraseña de tu cuenta Administrador de ControlPlus."/>
        <Label Content="_Usuario" Target="{Binding ElementName=UserName}" Padding="0,0,0,4"/>
        <TextBox Name="UserName" MaxLength="100" Padding="6"/>
        <Label Content="_Contraseña" Target="{Binding ElementName=Password}" Margin="0,10,0,0" Padding="0,0,0,4"/>
        <PasswordBox Name="Password" MaxLength="256" Padding="6"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,20,0,0">
            <Button Name="ContinueButton" IsDefault="True" MinWidth="100" Padding="8,5" Margin="0,0,8,0" Content="Continuar"/>
            <Button IsCancel="True" MinWidth="90" Padding="8,5" Content="Cancelar"/>
        </StackPanel>
    </StackPanel>
</Window>
'@
$reader = [System.Xml.XmlNodeReader]::new($layout)
try { $window = [Windows.Markup.XamlReader]::Load($reader) }
finally { $reader.Dispose() }
$userName = $window.FindName('UserName')
$passwordBox = $window.FindName('Password')
$window.Add_Loaded({ [void]$userName.Focus() })
$window.FindName('ContinueButton').Add_Click({
    if ([string]::IsNullOrWhiteSpace($userName.Text) -or $passwordBox.SecurePassword.Length -eq 0) {
        [void][Windows.MessageBox]::Show($window, 'Escribe tu usuario y contraseña de ControlPlus.',
            $window.Title, 'OK', 'Information')
        return
    }
    $window.DialogResult = $true
})
if ($window.ShowDialog() -ne $true) { return }
$credential = [pscredential]::new($userName.Text.Trim(), $passwordBox.SecurePassword)
$passwordBox.Clear()
try {
    $body = @{ userName = $credential.UserName; password = $credential.GetNetworkCredential().Password } | ConvertTo-Json -Compress
    $login = Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:5000/api/auth/login' -MaximumRedirection 0 -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body))
    if ($login.passwordChangeRequired -or $login.user.roles -notcontains 'ADMINISTRADOR') {
        throw 'Se requiere una cuenta Administrador vigente con contraseña definitiva.'
    }
    $id = [guid]::Parse([string]$login.user.id)
    $confirm = "¿Vincular la cuenta $($login.user.userName) como propietaria de esta instalación?"
    if ([Windows.MessageBox]::Show($confirm, $window.Title, 'YesNo', 'Question', 'No') -ne 'Yes') { return }
    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key | Out-Null }
    New-ItemProperty -LiteralPath $key -Name OwnerUserId -PropertyType String -Value $id.ToString() | Out-Null
    Write-Host 'Cuenta vinculada. Reinicia el servicio en una pausa de la tienda y entra en Administración.'
    [void][Windows.MessageBox]::Show('Cuenta vinculada. Reinicia el servicio y entra en Administración → Panel del propietario.',
        $window.Title, 'OK', 'Information')
}
catch {
    [void][Windows.MessageBox]::Show('No se vinculó la cuenta. Verifica que tus datos sean correctos y que ControlPlus esté en ejecución.',
        $window.Title, 'OK', 'Warning')
    throw
}
finally { $body = $null; $credential = $null; $login = $null }
