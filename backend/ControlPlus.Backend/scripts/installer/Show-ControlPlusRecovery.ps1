#requires -Version 5.1
<#
.SYNOPSIS
  Prepara y recupera una copia real de ControlPlus con confirmacion independiente.
.DESCRIPTION
  Las contraseñas se envian al proceso de recuperacion solo por stdin. La vista previa usa datos ficticios,
  no consulta PostgreSQL y no ejecuta el proceso de recuperacion.
#>
[CmdletBinding()]
param(
    [string]$PreviewOutputDirectory='',
    [ValidateSet('Existing','NewComputer')][string]$PreviewRecoveryMode='Existing',
    [ValidateSet('Install','Existing')][string]$PreviewPostgresMode='Existing'
)
$ErrorActionPreference='Stop'
$preview=-not [string]::IsNullOrWhiteSpace($PreviewOutputDirectory)
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'La recuperación requiere Windows.' }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
if (-not $preview) {
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) {
        [Windows.MessageBox]::Show('Este asistente necesita Windows de 64 bits. Abre Recuperar.cmd desde la carpeta completa de ControlPlus.','Recuperar ControlPlus') | Out-Null
        return
    }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try { $administrator=(New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    finally { $identity.Dispose() }
    if (-not $administrator) {
        try {
            $powershell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            Start-Process -FilePath $powershell -Verb RunAs -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -File "'+$PSCommandPath+'"') | Out-Null
        }
        catch { [Windows.MessageBox]::Show('Para recuperar los datos, abre Recuperar.cmd y acepta el permiso de Administrador de Windows.','Recuperar ControlPlus') | Out-Null }
        return
    }
}
[xml]$xaml=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="Recuperar ControlPlus" Width="980" Height="780" MinWidth="680" MinHeight="500" WindowStartupLocation="CenterScreen" Background="#F2F4F7" Foreground="#243142" FontFamily="Segoe UI" FontSize="14">
 <Window.Resources>
  <Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
  <Style x:Key="Heading" TargetType="TextBlock"><Setter Property="FontSize" Value="27"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,10"/></Style>
  <Style x:Key="Label" TargetType="TextBlock"><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,15,0,6"/></Style>
  <Style TargetType="TextBox"><Setter Property="Height" Value="40"/><Setter Property="Padding" Value="10,7"/><Setter Property="FontSize" Value="15"/><Setter Property="BorderBrush" Value="#8293A3"/><Setter Property="Background" Value="White"/></Style>
  <Style TargetType="PasswordBox"><Setter Property="Height" Value="40"/><Setter Property="Padding" Value="10,7"/><Setter Property="FontSize" Value="16"/><Setter Property="BorderBrush" Value="#8293A3"/><Setter Property="Background" Value="White"/></Style>
  <Style TargetType="Button"><Setter Property="Padding" Value="17,10"/><Setter Property="MinWidth" Value="105"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Background" Value="#285EA8"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="ButtonBorder" CornerRadius="6" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ButtonBorder" Property="Opacity" Value="0.88"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="ButtonBorder" Property="Opacity" Value="0.45"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="ButtonBorder" Property="BorderBrush" Value="#FD6D32"/><Setter TargetName="ButtonBorder" Property="BorderThickness" Value="2"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
 </Window.Resources>
 <Grid x:Name="Root" Background="#F2F4F7"><Grid.RowDefinitions><RowDefinition Height="86"/><RowDefinition Height="*"/><RowDefinition Height="86"/></Grid.RowDefinitions>
  <Border Background="White" BorderBrush="#D8E0E9" BorderThickness="0,0,0,1"><Grid Margin="28,16"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><Image x:Name="Logo" Width="205" Height="45" HorizontalAlignment="Left" Stretch="Uniform"/><StackPanel Grid.Column="1" VerticalAlignment="Center"><TextBlock Text="RECUPERACIÓN DE DATOS" Foreground="#285EA8" FontWeight="Bold" FontSize="12"/><TextBlock x:Name="VersionText" Text="ControlPlus para Windows" Foreground="#607285" FontSize="12" Margin="0,4,0,0"/></StackPanel></Grid></Border>
  <Grid Grid.Row="1"><Grid.ColumnDefinitions><ColumnDefinition Width="212"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
   <Border Background="#2A3B4F"><StackPanel Margin="25,29"><TextBlock Text="Recupera tu operación" Foreground="White" FontSize="18" FontWeight="SemiBold" Margin="0,0,0,28"/><TextBlock x:Name="Step0" Text="1   Elegir la copia" Foreground="White" FontWeight="SemiBold" Margin="0,0,0,24"/><TextBlock x:Name="Step1" Text="2   Preparar y revisar" Foreground="#B9CADB" Margin="0,0,0,24"/><TextBlock x:Name="Step2" Text="3   Confirmar recuperación" Foreground="#B9CADB" Margin="0,0,0,24"/><TextBlock x:Name="Step3" Text="4   Comprobar el resultado" Foreground="#B9CADB" Margin="0,0,0,35"/><Border BorderBrush="#52677F" BorderThickness="0,1,0,0" Padding="0,18,0,0"><TextBlock Text="Primero se comprueba una copia separada. Los datos de operación solo se reemplazan después de tu confirmación." Foreground="#D7E0EA" FontSize="13"/></Border></StackPanel></Border>
   <ScrollViewer x:Name="BodyScroll" Grid.Column="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><Grid Margin="34,27,34,20">
    <StackPanel x:Name="Page0">
     <TextBlock Text="Elige la copia que vas a recuperar" Style="{StaticResource Heading}"/><TextBlock x:Name="ModeText" Foreground="#526172" Margin="0,0,0,6"/>
     <Border Background="#FFF3DE" BorderBrush="#D7A444" BorderThickness="1" CornerRadius="6" Padding="12" Margin="0,10,0,0"><TextBlock Text="Antes de recuperar, avisa al responsable del negocio y termina el trabajo en ControlPlus. Las operaciones posteriores a la copia no estarán en la información recuperada."/></Border>
     <TextBlock Text="Archivo de respaldo" Style="{StaticResource Label}"/><DockPanel><Button x:Name="BrowseBackup" Content="Elegir archivo" DockPanel.Dock="Right" Margin="8,0,0,0" Padding="12,9"/><TextBox x:Name="BackupFile" IsReadOnly="True"/></DockPanel>
     <TextBlock Text="Selecciona el archivo .dump o .dump.cpbk guardado en el USB, otro disco o la carpeta de la nube." Foreground="#607285" FontSize="12" Margin="0,5,0,0"/>
     <TextBlock Text="Contraseña de esta copia" Style="{StaticResource Label}"/><PasswordBox x:Name="BackupPassphrase"/>
     <TextBlock Text="Para .cpbk, usa su contraseña. Con .dump en otro equipo, elige al menos 12 caracteres para tus futuros respaldos y guarda la clave fuera del computador." TextWrapping="Wrap" Foreground="#607285" FontSize="12" Margin="0,5,0,0"/>
     <TextBlock x:Name="PostgresPasswordLabel" Text="Contraseña actual del usuario postgres" Style="{StaticResource Label}"/><PasswordBox x:Name="PostgresPassword"/>
     <TextBlock x:Name="PostgresPasswordHelp" Text="Se usa para preparar y recuperar la base de datos de este equipo. La contraseña de PostgreSQL se conserva." Foreground="#607285" FontSize="12" Margin="0,5,0,0"/>
     <StackPanel x:Name="PostgresConfirmationPanel" Visibility="Collapsed"><TextBlock Text="Confirma la contraseña nueva de PostgreSQL" Style="{StaticResource Label}"/><PasswordBox x:Name="PostgresPasswordConfirmation" MaxLength="128"/></StackPanel>
     <StackPanel x:Name="OriginalConfigurationPanel"><TextBlock Text="Configuración privada del equipo anterior · opcional" Style="{StaticResource Label}"/><DockPanel><Button x:Name="BrowseConfiguration" Content="Elegir archivo" DockPanel.Dock="Right" Margin="8,0,0,0" Padding="12,9"/><TextBox x:Name="OriginalConfigurationPath" IsReadOnly="True"/></DockPanel><TextBlock Text="Si conservas api-secrets.json, puedes seleccionarlo para mantener sus ajustes compatibles. Contiene información privada; entrégalo solo al soporte autorizado. Si lo omites, se prepararán ajustes nuevos." Foreground="#607285" FontSize="12" Margin="0,5,0,0"/></StackPanel>
    </StackPanel>
    <StackPanel x:Name="Page1" Visibility="Collapsed"><TextBlock x:Name="ProgressHeading" Text="Preparando una copia separada" Style="{StaticResource Heading}"/><TextBlock x:Name="ProgressMessage" Text="Comprobando el archivo y los datos de acceso…" Foreground="#526172" FontSize="16" Margin="0,8,0,22"/><ProgressBar x:Name="Progress" IsIndeterminate="True" Height="10" Foreground="#285EA8" Background="#D9E3EF" BorderThickness="0"/><TextBlock x:Name="ProgressHelp" Text="Espera a que termine. Al preparar la copia todavía no se reemplazan los datos de operación." Foreground="#607285" Margin="0,20,0,0"/></StackPanel>
    <StackPanel x:Name="Page2" Visibility="Collapsed"><TextBlock Text="Revisa y confirma la recuperación" Style="{StaticResource Heading}"/><TextBlock Text="La copia ya se preparó por separado. Comprueba que corresponde al negocio y a la información que necesitas." Foreground="#526172" Margin="0,0,0,18"/>
     <Border Background="White" BorderBrush="#C7D0DA" BorderThickness="1" CornerRadius="8" Padding="17"><StackPanel><TextBlock Text="COPIA ELEGIDA" FontWeight="Bold" Foreground="#607285" FontSize="12"/><TextBlock x:Name="SummaryFile" Margin="0,5,0,12"/><TextBlock x:Name="SummaryBusiness" FontWeight="SemiBold" FontSize="20" Margin="0,0,0,12"/><TextBlock x:Name="SummaryCounts" Margin="0,0,0,10"/><TextBlock x:Name="SummaryLatestSale" Margin="0,0,0,12"/><TextBlock x:Name="SummaryDestination" FontWeight="SemiBold"/></StackPanel></Border>
     <Border Background="#FFF3DE" BorderBrush="#D7A444" BorderThickness="1" CornerRadius="6" Padding="12" Margin="0,16,0,0"><TextBlock x:Name="ReplacementWarning"/></Border>
     <TextBlock Text="Escribe RESTAURAR para confirmar" Style="{StaticResource Label}"/><TextBox x:Name="Confirmation" MaxLength="9"/>
     <CheckBox x:Name="Acknowledge" Content="Soy responsable de esta recuperación y revisé la copia elegida." Margin="0,13,0,0"/>
    </StackPanel>
    <StackPanel x:Name="Page3" Visibility="Collapsed"><TextBlock x:Name="ResultHeading" Text="Recuperación terminada" Style="{StaticResource Heading}"/><TextBlock x:Name="ResultMessage" Foreground="#526172" FontSize="16" Margin="0,8,0,20"/><Border Background="White" BorderBrush="#C7D0DA" BorderThickness="1" CornerRadius="8" Padding="18"><TextBlock x:Name="ResultChecks" Text="Antes de volver a trabajar: revisa las últimas ventas, la caja y las existencias. Comprueba las operaciones posteriores a la copia y crea un nuevo respaldo."/></Border><Button x:Name="OpenApplication" Content="Abrir ControlPlus" HorizontalAlignment="Left" Margin="0,20,0,0" Visibility="Collapsed"/></StackPanel>
   </Grid></ScrollViewer>
  </Grid>
  <Border Grid.Row="2" Background="White" BorderBrush="#D8E0E9" BorderThickness="0,1,0,0"><Grid Margin="26,14"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="12"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock x:Name="FormError" Foreground="#A83232" VerticalAlignment="Center" Margin="0,0,15,0"/><Button x:Name="CancelPrepared" Content="Descartar preparación" Grid.Column="1" Background="#E8EDF3" Foreground="#243142" Visibility="Collapsed"/><Button x:Name="Next" Content="Preparar copia" Grid.Column="3"/></Grid></Border>
 </Grid>
</Window>
'@
$reader=New-Object Xml.XmlNodeReader($xaml)
try { $window=[Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Close() }
$names=@('Root','Logo','VersionText','BodyScroll','Step0','Step1','Step2','Step3','Page0','Page1','Page2','Page3','ModeText','BrowseBackup','BackupFile','BackupPassphrase','PostgresPassword','PostgresPasswordLabel','PostgresPasswordHelp','PostgresConfirmationPanel','PostgresPasswordConfirmation','OriginalConfigurationPanel','BrowseConfiguration','OriginalConfigurationPath','ProgressHeading','ProgressMessage','Progress','ProgressHelp','SummaryFile','SummaryBusiness','SummaryCounts','SummaryLatestSale','SummaryDestination','ReplacementWarning','Confirmation','Acknowledge','ResultHeading','ResultMessage','ResultChecks','OpenApplication','FormError','CancelPrepared','Next')
$ui=@{}; foreach ($name in $names) { $ui[$name]=$window.FindName($name) }
$script:recoveryPage=0; $script:recoveryBusy=$false; $script:recoveryOperation=''; $script:recoveryReceiptId=''
$script:recoveryWorker=$null; $script:recoveryLineTask=$null; $script:recoveryResponse=$null; $script:recoveryProtocolInvalid=$false
$script:recoveryErrorCode=''; $script:recoverySuccessful=$false; $script:recoveryReplacesExisting=$false
$script:recoveryReady=$true; $script:recoveryPostgresPlan=$PreviewPostgresMode
$script:recoveryExisting=$(if ($preview) { $PreviewRecoveryMode -eq 'Existing' } else { $null -ne (Get-Service -Name ControlPlus -ErrorAction SilentlyContinue) })
$ui.ModeText.Text=$(if ($script:recoveryExisting) { 'Recuperación en este equipo: se comprobará una copia antes de sustituir los datos que utiliza ControlPlus.' } else { 'Recuperación en otro equipo: necesitas la copia y su contraseña. También puedes conservar los ajustes privados del equipo anterior.' })
$ui.OriginalConfigurationPanel.Visibility=$(if ($script:recoveryExisting) { 'Collapsed' } else { 'Visible' })
$script:recoveryHelperRoot=Join-Path $PSScriptRoot 'helpers'
if (-not (Test-Path -LiteralPath (Join-Path $script:recoveryHelperRoot 'Install-ControlPlus.PostgreSql.ps1') -PathType Leaf)) { $script:recoveryHelperRoot=$PSScriptRoot }
try {
    . (Join-Path $script:recoveryHelperRoot 'Install-ControlPlus.PostgreSql.ps1')
    if (-not $preview) { $script:recoveryPostgresPlan=Get-ControlPlusPostgreSqlPlan }
    if ($script:recoveryPostgresPlan -eq 'Install') {
        $ui.PostgresPasswordLabel.Text='Crea la contraseña de PostgreSQL'
        $ui.PostgresPasswordHelp.Text='PostgreSQL 18 se instalará automáticamente. Usa 12 a 128 caracteres con mayúscula, minúscula y número. Puedes usar letras, números y ! @ % _ + . -'
        $ui.PostgresPassword.MaxLength=128; $ui.PostgresConfirmationPanel.Visibility='Visible'
    }
}
catch { $script:recoveryReady=$false; $ui.ModeText.Text='No fue posible preparar PostgreSQL 18. Solicita la revisión de su servicio, versión y herramientas antes de recuperar los datos.'; $ui.ModeText.Foreground='#A83232' }
$logoPath=Join-Path $PSScriptRoot 'controlplus-logo.png'
if (-not (Test-Path -LiteralPath $logoPath)) { $logoPath=Join-Path $PSScriptRoot '..\..\frontend\public\controlplus-logo.png' }
if (Test-Path -LiteralPath $logoPath) { $ui.Logo.Source=New-Object Windows.Media.Imaging.BitmapImage([Uri](Resolve-Path -LiteralPath $logoPath).Path) }
try {
    $manifestPath=Join-Path $PSScriptRoot 'manifest.json'
    if (Test-Path -LiteralPath $manifestPath) { $version=(Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json).productVersion }
    else { $version=(Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\frontend\package.json') -Raw -Encoding UTF8 | ConvertFrom-Json).version }
    if ([string]$version -cmatch '\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z') { $ui.VersionText.Text='ControlPlus '+$version+' · Windows 64 bits' }
} catch { }

function Update-RecoveryButtons {
    $ui.CancelPrepared.Visibility=$(if ($script:recoveryPage -eq 2) { 'Visible' } else { 'Collapsed' })
    $ui.CancelPrepared.IsEnabled=-not $script:recoveryBusy
    $ui.Next.Content=$(if ($script:recoveryPage -eq 2) { 'Recuperar datos' } elseif ($script:recoveryPage -eq 3) { 'Cerrar' } else { 'Preparar copia' })
    $allowed=-not $script:recoveryBusy -and $script:recoveryReady
    if ($script:recoveryPage -eq 2) { $allowed=$allowed -and -not [string]::IsNullOrWhiteSpace($script:recoveryReceiptId) -and $ui.Confirmation.Text -ceq 'RESTAURAR' -and $ui.Acknowledge.IsChecked -eq $true }
    if ($script:recoveryPage -eq 1) { $allowed=$false }
    $ui.Next.IsEnabled=$allowed
}
function Show-RecoveryPage([int]$Page) {
    $script:recoveryPage=$Page
    for ($i=0;$i -le 3;$i++) { $ui['Page'+$i].Visibility=$(if ($i -eq $Page) { 'Visible' } else { 'Collapsed' }); $ui['Step'+$i].Foreground=$(if ($i -eq $Page) { 'White' } else { '#B9CADB' }); $ui['Step'+$i].FontWeight=$(if ($i -eq $Page) { 'SemiBold' } else { 'Normal' }) }
    $ui.FormError.Text=''; $ui.BodyScroll.ScrollToTop(); Update-RecoveryButtons
}
function Get-RecoveryErrorMessage([string]$Code) {
    switch -Exact ($Code) {
        'RECOVERY_WINDOWS_ADMIN_REQUIRED' { return 'Abre Recuperar.cmd y acepta el permiso de Administrador de Windows para continuar.' }
        'RECOVERY_TOOLS_MISSING' { return 'Faltan herramientas de PostgreSQL 18. Revisa su instalación con el responsable técnico.' }
        'RECOVERY_VERSION_UNSUPPORTED' { return 'La aplicación instalada no incluye esta recuperación. Usa el paquete completo y actualizado de ControlPlus.' }
        'RECOVERY_FULL_PACKAGE_REQUIRED' { return 'Para recuperar en otro equipo necesitas el ZIP completo de ControlPlus. Extrae todo el paquete y abre Recuperar.cmd desde esa carpeta.' }
        'RECOVERY_CONFIGURATION_INVALID' { return 'La configuración privada no es válida para esta recuperación. Comprueba que elegiste el archivo correcto y solicita soporte.' }
        'RECOVERY_FUTURE_BACKUP_KEY_REQUIRED' { return 'Para .dump en otro equipo, escribe en Contraseña de esta copia la clave de tus futuros respaldos y guárdala fuera del computador, o elige la configuración privada anterior.' }
        'RECOVERY_FUTURE_BACKUP_KEY_REQUIRED' { return 'Para .dump en otro equipo, escribe en Contraseña de esta copia la clave de tus futuros respaldos y guárdala fuera del computador, o elige la configuración privada anterior.' }
        'RECOVERY_PREVIOUS_INSTALLATION' { return 'Hay archivos de una instalación anterior. Consérvalos y solicita revisión antes de recuperar en este equipo.' }
        'RECOVERY_POSTGRES_VERSION_UNSUPPORTED' { return 'El servidor debe ser PostgreSQL 18. Solicita la revisión de su versión antes de continuar.' }
        'RECOVERY_POSTGRES_ADMIN_REQUIRED' { return 'La cuenta postgres necesita permisos de administrador de PostgreSQL para recuperar la base. Solicita ayuda al responsable técnico.' }
        'RECOVERY_DATABASE_COMMAND_FAILED' { return 'No fue posible completar el paso de PostgreSQL. Revisa su servicio y los datos de acceso con soporte.' }
        'RECOVERY_PASSWORD_REQUIRED' { return 'Escribe la contraseña actual del usuario postgres y la contraseña de la copia protegida.' }
        'RECOVERY_CONNECTION_FAILED' { return 'No se pudo conectar con PostgreSQL. Revisa su servicio y la contraseña actual del usuario postgres.' }
        'RECOVERY_BACKUP_INVALID' { return 'No fue posible verificar esa copia. Elige el archivo completo de respaldo y comprueba su contraseña.' }
        'RECOVERY_BACKUP_KEY_OR_FORMAT_INVALID' { return 'No fue posible abrir la copia. Comprueba su contraseña y que el archivo seleccionado esté completo.' }
        'RECOVERY_BACKUP_RESTORE_FAILED' { return 'La copia no pudo prepararse correctamente. Conserva el archivo y solicita soporte antes de intentar recuperarlo.' }
        'RECOVERY_HISTORY_MISMATCH' { return 'Esta copia pertenece a una versión de ControlPlus diferente. Solicita el paquete compatible antes de recuperarla.' }
        'RECOVERY_BACKUP_NOT_COMPATIBLE' { return 'La copia no contiene una instalación compatible de ControlPlus. Revisa el archivo elegido con soporte.' }
        'RECOVERY_ADMINISTRATOR_MISSING' { return 'La copia no tiene una cuenta Administrador válida para ingresar. Solicita revisión antes de recuperarla.' }
        'RECOVERY_CANDIDATE_INVALID' { return 'La copia preparada ya no está disponible o no pasó la revisión. Solicita soporte antes de preparar otra.' }
        'RECOVERY_CONFIGURATION_REQUIRED' { return 'Selecciona el archivo de configuración privada del equipo anterior para recuperar en este equipo nuevo.' }
        'RECOVERY_CONFIRMATION_REQUIRED' { return 'Revisa el resumen y escribe RESTAURAR para confirmar la recuperación.' }
        'RECOVERY_PREPARATION_CHANGED' { return 'La preparación ya no coincide con la copia o el equipo. Solicita revisión y prepara nuevamente la recuperación.' }
        'RECOVERY_SAFETY_BACKUP_FAILED' { return 'No se pudo guardar la copia de seguridad previa. La recuperación se detuvo; solicita soporte para revisar el espacio y los permisos.' }
        'RECOVERY_APPLY_FAILED_ROLLED_BACK' { return 'La recuperación no terminó. El asistente devolvió ControlPlus a su estado anterior; solicita soporte antes de repetirla.' }
        'RECOVERY_ROLLBACK_FAILED' { return 'La recuperación se interrumpió y requiere revisión técnica. Conserva todos los archivos y evita registrar operaciones hasta que soporte compruebe el equipo.' }
        default { return 'No fue posible completar este paso. Conserva la copia y solicita soporte con el código indicado: '+$(if ($Code -cmatch '\A(?:RECOVERY|POSTGRES)_[A-Z_]+\z') { $Code } else { 'RECOVERY_OPERATION_FAILED' }) }
    }
}
function Set-RecoverySummary($Prepared) {
    if ([string]$Prepared.ReceiptId -cnotmatch '\A[a-fA-F0-9-]{16,80}\z' -or $Prepared.ReplacesExisting -isnot [bool] -or $null -eq $Prepared.Summary) { throw 'Invalid recovery preparation' }
    $summary=$Prepared.Summary
    $ui.SummaryFile.Text=([string]$summary.BackupFile).Substring(0,[Math]::Min(240,([string]$summary.BackupFile).Length))
    $ui.SummaryBusiness.Text=([string]$summary.EstablishmentName).Substring(0,[Math]::Min(150,([string]$summary.EstablishmentName).Length))
    $products=0L; $sales=0L
    if (-not [long]::TryParse([string]$summary.Products,[ref]$products) -or $products -lt 0 -or -not [long]::TryParse([string]$summary.Sales,[ref]$sales) -or $sales -lt 0) { throw 'Invalid recovery summary' }
    $script:recoveryReceiptId=[string]$Prepared.ReceiptId
    $script:recoveryReplacesExisting=$Prepared.ReplacesExisting
    $ui.SummaryCounts.Text='Productos: '+$products.ToString('N0')+'   ·   Ventas: '+$sales.ToString('N0')
    $ui.SummaryLatestSale.Text='Última venta de la copia: '+([string]$summary.LatestSale).Substring(0,[Math]::Min(100,([string]$summary.LatestSale).Length))
    $ui.SummaryDestination.Text=$(if ($Prepared.ReplacesExisting) { 'Destino: ControlPlus que ya funciona en este equipo.' } else { 'Destino: instalación recuperada en este equipo nuevo.' })
    $ui.ReplacementWarning.Text=$(if ($Prepared.ReplacesExisting) { 'Al confirmar, se detendrá ControlPlus y se reemplazarán sus datos por los de esta copia. Las operaciones posteriores a la copia no estarán en los datos recuperados. El proceso conserva la base anterior para recuperación.' } else { 'Al confirmar, este equipo usará los datos de la copia elegida. Revisa con el responsable qué operaciones posteriores debes volver a registrar.' })
    $ui.Confirmation.Clear(); $ui.Acknowledge.IsChecked=$false
}
function Clear-RecoverySecrets { $ui.BackupPassphrase.Clear(); $ui.PostgresPassword.Clear(); $ui.PostgresPasswordConfirmation.Clear() }
function Close-RecoveryWorker {
    if ($script:recoveryWorker) { $script:recoveryWorker.Dispose() }
    $script:recoveryWorker=$null; $script:recoveryLineTask=$null; $script:recoveryErrorTask=$null
}
function Start-RecoveryOperation([ValidateSet('prepare','apply','discard')][string]$Operation) {
    if ($preview -or $script:recoveryBusy -or -not $script:recoveryReady) { return }
    $request=@{}; $bytes=$null
    try {
        if ([string]::IsNullOrEmpty($ui.PostgresPassword.Password)) { $ui.FormError.Text=$(if ($script:recoveryPostgresPlan -eq 'Install') { 'Crea y confirma la contraseña nueva de PostgreSQL.' } else { 'Escribe la contraseña actual del usuario postgres.' }); return }
        if ($Operation -eq 'prepare') {
            if (-not (Test-Path -LiteralPath $ui.BackupFile.Text -PathType Leaf) -or $ui.BackupFile.Text -notmatch '(?i)\.dump(?:\.cpbk)?$') { $ui.FormError.Text='Elige un archivo de respaldo completo: .dump o .dump.cpbk.'; return }
            if ($ui.BackupFile.Text -match '(?i)\.cpbk$' -and [string]::IsNullOrEmpty($ui.BackupPassphrase.Password)) { $ui.FormError.Text='Escribe la contraseña de la copia protegida que seleccionaste.'; return }
            if ($script:recoveryPostgresPlan -eq 'Install') {
                try { Assert-ControlPlusPostgreSqlPassword $ui.PostgresPassword.Password $ui.PostgresPasswordConfirmation.Password }
                catch { $ui.FormError.Text='Revisa la contraseña nueva de PostgreSQL: 12 a 128 caracteres permitidos, mayúscula, minúscula, número y confirmación igual.'; return }
            }
            if (-not $script:recoveryExisting -and -not [string]::IsNullOrWhiteSpace($ui.OriginalConfigurationPath.Text) -and -not (Test-Path -LiteralPath $ui.OriginalConfigurationPath.Text -PathType Leaf)) { $ui.FormError.Text='El archivo de configuración seleccionado ya no está disponible. Elígelo de nuevo o continúa sin ese archivo.'; return }
            $request=@{ BackupFile=$ui.BackupFile.Text; BackupPassphrase=$ui.BackupPassphrase.Password; PostgresPassword=$ui.PostgresPassword.Password }
            if ($script:recoveryPostgresPlan -eq 'Install') { $request.PostgresPasswordConfirmation=$ui.PostgresPasswordConfirmation.Password }
            if (-not $script:recoveryExisting -and -not [string]::IsNullOrWhiteSpace($ui.OriginalConfigurationPath.Text)) { $request.OriginalConfigurationPath=$ui.OriginalConfigurationPath.Text }
        }
        else {
            if ([string]::IsNullOrEmpty($script:recoveryReceiptId)) { $ui.FormError.Text='Prepara y revisa la copia antes de continuar.'; return }
            $request=@{ ReceiptId=$script:recoveryReceiptId; PostgresPassword=$ui.PostgresPassword.Password }
            if ($Operation -eq 'apply') {
                if ($ui.Confirmation.Text -cne 'RESTAURAR' -or $ui.Acknowledge.IsChecked -ne $true) { $ui.FormError.Text='Escribe RESTAURAR y confirma que revisaste la copia elegida.'; return }
                $request.Confirmation=$ui.Confirmation.Text
            }
        }
        $workerFile=Join-Path $PSScriptRoot 'Recovery.Worker.ps1'
        if (-not (Test-Path -LiteralPath $workerFile -PathType Leaf)) { throw 'Missing recovery worker' }
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $info.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+$workerFile+'" -Operation '+$Operation+' -PackageDirectory "'+$PSScriptRoot+'"'
        $info.WorkingDirectory=$PSScriptRoot; $info.UseShellExecute=$false; $info.CreateNoWindow=$true
        $info.RedirectStandardInput=$true; $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
        $info.StandardOutputEncoding=New-Object Text.UTF8Encoding($false)
        $script:recoveryWorker=New-Object Diagnostics.Process; $script:recoveryWorker.StartInfo=$info
        if (-not $script:recoveryWorker.Start()) { throw 'Recovery process unavailable' }
        $script:recoveryBusy=$true; $script:recoveryOperation=$Operation; $script:recoveryResponse=$null; $script:recoveryProtocolInvalid=$false; $script:recoveryErrorCode=''
        $script:recoveryErrorTask=$script:recoveryWorker.StandardError.ReadToEndAsync(); $script:recoveryLineTask=$script:recoveryWorker.StandardOutput.ReadLineAsync()
        $bytes=[Text.Encoding]::UTF8.GetBytes(($request | ConvertTo-Json -Compress))
        $script:recoveryWorker.StandardInput.BaseStream.Write($bytes,0,$bytes.Length); $script:recoveryWorker.StandardInput.BaseStream.Flush(); $script:recoveryWorker.StandardInput.Close()
        $ui.ProgressHeading.Text=$(if ($Operation -eq 'prepare') { 'Preparando una copia separada' } elseif ($Operation -eq 'apply') { 'Recuperando los datos de operación' } else { 'Descartando la copia preparada' })
        $ui.ProgressMessage.Text='Comprobando el paso solicitado…'
        $ui.ProgressHelp.Text=$(if ($Operation -eq 'prepare') { 'Espera a que termine. Al preparar la copia todavía no se reemplazan los datos de operación.' } else { 'Mantén esta ventana abierta. El asistente comprobará el resultado antes de finalizar.' })
        $ui.BackupPassphrase.Clear()
        Show-RecoveryPage 1
        $script:recoveryTimer.Start()
    }
    catch {
        if ($script:recoveryBusy -and $script:recoveryWorker) {
            try { $script:recoveryWorker.StandardInput.Close() } catch { }
            Show-RecoveryPage 1
            $ui.ProgressMessage.Text='No pudimos confirmar el inicio. Espera el resultado y conserva esta ventana si necesitas soporte.'
            $script:recoveryProtocolInvalid=$true; $script:recoveryTimer.Start()
        }
        else { $ui.FormError.Text='No fue posible iniciar el paso solicitado. Conserva esta ventana y solicita soporte.'; Close-RecoveryWorker }
    }
    finally { if ($bytes) { [Array]::Clear($bytes,0,$bytes.Length) }; $request.Clear(); $bytes=$null; $request=$null }
}
function Complete-RecoveryOperation([int]$ExitCode) {
    $script:recoveryBusy=$false
    $response=$script:recoveryResponse
    if ($ExitCode -ne 0 -or $script:recoveryProtocolInvalid -or $null -eq $response) {
        if ($script:recoveryOperation -eq 'prepare') { Show-RecoveryPage 0; $ui.FormError.Text=Get-RecoveryErrorMessage $script:recoveryErrorCode }
        elseif ($script:recoveryOperation -eq 'discard') { Show-RecoveryPage 2; $ui.FormError.Text='No se pudo descartar la preparación. Conserva el equipo y solicita soporte.' }
        else { Show-RecoveryPage 3; $ui.ResultHeading.Text='La recuperación requiere revisión'; $ui.ResultMessage.Text=Get-RecoveryErrorMessage $script:recoveryErrorCode; $ui.ResultChecks.Text='Conserva la copia y los archivos de recuperación. Solicita soporte antes de repetir la operación.'; Clear-RecoverySecrets }
        return
    }
    if ($script:recoveryOperation -eq 'prepare' -and $response.type -ceq 'prepared') {
        try { Set-RecoverySummary $response; Show-RecoveryPage 2 }
        catch { Show-RecoveryPage 0; $ui.FormError.Text='No fue posible verificar el resumen de la copia. Solicita soporte antes de confirmar una recuperación.' }
    }
    elseif ($script:recoveryOperation -eq 'apply' -and $response.type -ceq 'completed' -and $response.code -ceq 'CONTROLPLUS_RECOVERY_OK') {
        $script:recoveryReceiptId=''; $script:recoverySuccessful=$true; Clear-RecoverySecrets
        Show-RecoveryPage 3; $ui.ResultHeading.Text='ControlPlus se recuperó correctamente'
        $ui.ResultMessage.Text='La aplicación está disponible con los datos de la copia elegida. Revisa la operación antes de continuar trabajando.'
        $ui.OpenApplication.Visibility='Visible'
    }
    elseif ($script:recoveryOperation -eq 'discard' -and $response.type -ceq 'completed' -and $response.code -ceq 'RECOVERY_DISCARDED') {
        $script:recoveryReceiptId=''; Show-RecoveryPage 0; $ui.FormError.Text='La preparación se descartó. Puedes elegir otra copia o cerrar el asistente.'
    }
    else { Show-RecoveryPage 3; $ui.ResultHeading.Text='No pudimos confirmar el resultado'; $ui.ResultMessage.Text='Conserva esta ventana y solicita soporte para revisar la recuperación.'; Clear-RecoverySecrets }
}
$script:recoveryTimer=New-Object Windows.Threading.DispatcherTimer
$script:recoveryTimer.Interval=[TimeSpan]::FromMilliseconds(150)
$script:recoveryTimer.Add_Tick({
    try {
        $count=0
        while ($script:recoveryLineTask -and $script:recoveryLineTask.IsCompleted -and $count -lt 50) {
            $line=$script:recoveryLineTask.Result; $count++
            if ($null -eq $line) { $script:recoveryLineTask=$null; break }
            try {
                $event=$line | ConvertFrom-Json -ErrorAction Stop
                if ($event.type -ceq 'progress') { $ui.ProgressMessage.Text='Procesando la copia y comprobando su contenido. Espera a que termine este paso.' }
                elseif ($event.type -ceq 'error') { $script:recoveryErrorCode=[string]$event.code }
                elseif ($event.type -ceq 'prepared' -or $event.type -ceq 'completed') { if ($script:recoveryResponse) { $script:recoveryProtocolInvalid=$true }; $script:recoveryResponse=$event }
                else { $script:recoveryProtocolInvalid=$true }
            }
            catch { $script:recoveryProtocolInvalid=$true }
            $script:recoveryLineTask=$script:recoveryWorker.StandardOutput.ReadLineAsync()
        }
        if ($script:recoveryWorker -and $script:recoveryWorker.HasExited -and -not $script:recoveryLineTask) {
            $script:recoveryTimer.Stop(); Complete-RecoveryOperation $script:recoveryWorker.ExitCode; Close-RecoveryWorker
        }
    }
    catch { $script:recoveryTimer.Stop(); $script:recoveryProtocolInvalid=$true; if ($script:recoveryWorker -and $script:recoveryWorker.HasExited) { Complete-RecoveryOperation 1; Close-RecoveryWorker } else { $ui.ProgressMessage.Text='No fue posible leer el estado. Mantén esta ventana abierta y solicita soporte.' } }
})
$ui.BrowseBackup.Add_Click({ $dialog=New-Object Microsoft.Win32.OpenFileDialog; $dialog.Title='Elige la copia de ControlPlus'; $dialog.Filter='Copias de ControlPlus (*.dump;*.dump.cpbk)|*.dump;*.dump.cpbk'; if ($dialog.ShowDialog() -eq $true) { $ui.BackupFile.Text=$dialog.FileName } })
$ui.BrowseConfiguration.Add_Click({ $dialog=New-Object Microsoft.Win32.OpenFileDialog; $dialog.Title='Elige la configuración privada del equipo anterior'; $dialog.Filter='Configuración privada (api-secrets.json)|api-secrets.json|Archivos JSON (*.json)|*.json'; if ($dialog.ShowDialog() -eq $true) { $ui.OriginalConfigurationPath.Text=$dialog.FileName } })
$ui.Confirmation.Add_TextChanged({ Update-RecoveryButtons }); $ui.Acknowledge.Add_Click({ Update-RecoveryButtons })
$ui.Next.Add_Click({ if ($script:recoveryBusy) { return }; if ($script:recoveryPage -eq 0) { Start-RecoveryOperation 'prepare' } elseif ($script:recoveryPage -eq 2) { Start-RecoveryOperation 'apply' } elseif ($script:recoveryPage -eq 3) { $window.Close() } })
$ui.CancelPrepared.Add_Click({ if (-not $script:recoveryBusy) { Start-RecoveryOperation 'discard' } })
$ui.OpenApplication.Add_Click({ try { . (Join-Path $script:recoveryHelperRoot 'Set-ControlPlusBrowser.ps1'); Open-ControlPlusBrowser } catch { $ui.FormError.Text='Abre ControlPlus desde el acceso directo del escritorio para revisar la operación.' } })
$window.Add_Closing({ param($sender,$eventArgs)
    if ($script:recoveryBusy) { $eventArgs.Cancel=$true; [Windows.MessageBox]::Show('Espera a que termine el paso actual. Cerrar durante una recuperación puede interrumpir la comprobación.','Recuperar ControlPlus') | Out-Null }
    elseif ($script:recoveryPage -eq 2 -and -not [string]::IsNullOrEmpty($script:recoveryReceiptId)) { $eventArgs.Cancel=$true; [Windows.MessageBox]::Show('Hay una copia preparada por separado. Pulsa Descartar preparación para retirarla antes de cerrar. Los datos de operación todavía no se han reemplazado.','Recuperar ControlPlus') | Out-Null }
    else { Clear-RecoverySecrets; $script:recoveryTimer.Stop(); Close-RecoveryWorker }
})

if ($preview) {
    $previewPath=[IO.Path]::GetFullPath($PreviewOutputDirectory)
    $tempRoot=[IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')+'\'
    if (-not $previewPath.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw 'Las vistas previas deben quedar en una carpeta temporal propia.' }
    New-Item -ItemType Directory -Path $previewPath -Force | Out-Null
    $ui.VersionText.Text+=' · Ejemplo'; $ui.BackupFile.Text='E:\ControlPlus\controlplus-20261209-1400.dump.cpbk'
    $ui.BackupPassphrase.Password='SoloEjemploDeCopia'; $ui.PostgresPassword.Password='SoloEjemploPostgres1'; $ui.PostgresPasswordConfirmation.Password='SoloEjemploPostgres1'
    $ui.OriginalConfigurationPath.Text='E:\ControlPlus-Privado\api-secrets.json'
    for ($page=0;$page -le 3;$page++) {
        if ($page -eq 2) { Set-RecoverySummary ([pscustomobject]@{ReceiptId=('a'*32);ReplacesExisting=($PreviewRecoveryMode -eq 'Existing');Summary=[pscustomobject]@{BackupFile='controlplus-20261209-1400.dump.cpbk';EstablishmentName='Mi tienda · datos de demostración';Products=125;Sales=830;LatestSale='9 de diciembre de 2026, 2:00 p. m.'}}) }
        if ($page -eq 3) { $ui.ResultHeading.Text='ControlPlus se recuperó correctamente'; $ui.ResultMessage.Text='Ejemplo de resultado. La aplicación está disponible con los datos de la copia elegida.'; $ui.OpenApplication.Visibility='Visible' }
        Show-RecoveryPage $page
        $ui.Root.Width=980; $ui.Root.Height=740; $ui.Root.Measure((New-Object Windows.Size(980,740))); $ui.Root.Arrange((New-Object Windows.Rect(0,0,980,740))); $ui.Root.UpdateLayout()
        $bitmap=New-Object Windows.Media.Imaging.RenderTargetBitmap(1960,1480,192,192,[Windows.Media.PixelFormats]::Pbgra32); $bitmap.Render($ui.Root)
        $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder; $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream=[IO.File]::Create((Join-Path $previewPath ('recuperacion-'+($page+1)+'.png'))); try { $encoder.Save($stream) } finally { $stream.Dispose() }
    }
    Show-RecoveryPage 2; $ui.Confirmation.Text='RESTAURAR'; $ui.Acknowledge.IsChecked=$true; Update-RecoveryButtons
    $ui.Root.UpdateLayout(); $bitmap=New-Object Windows.Media.Imaging.RenderTargetBitmap(1960,1480,192,192,[Windows.Media.PixelFormats]::Pbgra32); $bitmap.Render($ui.Root)
    $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder; $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create((Join-Path $previewPath 'recuperacion-confirmacion.png')); try { $encoder.Save($stream) } finally { $stream.Dispose() }
    if ($PreviewRecoveryMode -eq 'NewComputer') {
        Show-RecoveryPage 0; $ui.BodyScroll.ScrollToBottom(); $ui.Root.UpdateLayout()
        $bitmap=New-Object Windows.Media.Imaging.RenderTargetBitmap(1960,1480,192,192,[Windows.Media.PixelFormats]::Pbgra32); $bitmap.Render($ui.Root)
        $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder; $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream=[IO.File]::Create((Join-Path $previewPath 'recuperacion-configuracion-equipo-anterior.png')); try { $encoder.Save($stream) } finally { $stream.Dispose() }
    }
    Clear-RecoverySecrets
    Write-Output 'RECOVERY_PREVIEW_OK'
    return
}
$workArea=[Windows.SystemParameters]::WorkArea
$window.MinWidth=[Math]::Min(680,$workArea.Width); $window.MinHeight=[Math]::Min(500,$workArea.Height)
$window.Width=[Math]::Min(980,$workArea.Width); $window.Height=[Math]::Min(780,$workArea.Height)
Show-RecoveryPage 0
[void]$window.ShowDialog()
