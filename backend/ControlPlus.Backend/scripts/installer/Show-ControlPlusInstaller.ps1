#requires -Version 5.1
<#
.SYNOPSIS
  Asistente gráfico para una instalación NUEVA de ControlPlus, desde un paquete ya compilado.
.DESCRIPTION
  No importa datos ni actualiza una instalación existente. El trabajador recibe los secretos solo por stdin.
  PreviewOutputDirectory dibuja pantallas con datos ficticios y NO ejecuta el trabajador ni consulta PostgreSQL.
#>
[CmdletBinding()]
param([string]$PreviewOutputDirectory = '')

$ErrorActionPreference = 'Stop'
$preview = -not [string]::IsNullOrWhiteSpace($PreviewOutputDirectory)
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'El instalador gráfico requiere Windows.' }
if (-not $preview) {
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) {
        Add-Type -AssemblyName PresentationFramework
        [Windows.MessageBox]::Show('Este paquete requiere Windows de 64 bits. Abre Instalar.cmd para iniciar el asistente correcto.', 'ControlPlus') | Out-Null
        return
    }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try { $administrator = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    finally { $identity.Dispose() }
    if (-not $administrator) {
        try {
            $powerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "' + $PSCommandPath + '"'
            Start-Process -FilePath $powerShell -Verb RunAs -WindowStyle Hidden -ArgumentList $arguments | Out-Null
        }
        catch {
            Add-Type -AssemblyName PresentationFramework
            [Windows.MessageBox]::Show('Para instalar, vuelve a abrir Instalar y acepta el permiso de Administrador.', 'ControlPlus') | Out-Null
        }
        return
    }
}

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Instalar ControlPlus" Width="980" Height="780" MinWidth="680" MinHeight="500"
        WindowStartupLocation="CenterScreen" Background="#F2F4F7" Foreground="#243142" FontFamily="Segoe UI" FontSize="14">
 <Window.Resources>
  <Style TargetType="TextBlock"><Setter Property="Foreground" Value="#243142"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
  <Style x:Key="Heading" TargetType="TextBlock"><Setter Property="FontSize" Value="27"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,10"/></Style>
  <Style x:Key="Label" TargetType="TextBlock"><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,16,0,6"/></Style>
  <Style TargetType="TextBox"><Setter Property="Height" Value="40"/><Setter Property="Padding" Value="10,7"/><Setter Property="FontSize" Value="15"/><Setter Property="BorderBrush" Value="#8293A3"/><Setter Property="Background" Value="White"/><Setter Property="VerticalContentAlignment" Value="Center"/></Style>
  <Style TargetType="PasswordBox"><Setter Property="Height" Value="40"/><Setter Property="Padding" Value="10,7"/><Setter Property="FontSize" Value="16"/><Setter Property="BorderBrush" Value="#8293A3"/><Setter Property="Background" Value="White"/><Setter Property="VerticalContentAlignment" Value="Center"/></Style>
  <Style TargetType="Button"><Setter Property="Padding" Value="20,11"/><Setter Property="MinWidth" Value="108"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Background" Value="#285EA8"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="ButtonBorder" CornerRadius="6" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ButtonBorder" Property="Opacity" Value="0.88"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="ButtonBorder" Property="Opacity" Value="0.45"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="ButtonBorder" Property="BorderBrush" Value="#FD6D32"/><Setter TargetName="ButtonBorder" Property="BorderThickness" Value="2"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
 </Window.Resources>
 <Grid x:Name="Root" Background="#F2F4F7">
  <Grid.RowDefinitions><RowDefinition Height="86"/><RowDefinition Height="*"/><RowDefinition Height="86"/></Grid.RowDefinitions>
  <Border Background="White" BorderBrush="#D8E0E9" BorderThickness="0,0,0,1">
   <Grid Margin="28,16"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <Image x:Name="Logo" Width="205" Height="45" HorizontalAlignment="Left" Stretch="Uniform"/>
    <StackPanel Grid.Column="1" VerticalAlignment="Center"><TextBlock Text="INSTALACIÓN NUEVA" FontSize="12" FontWeight="Bold" Foreground="#285EA8" HorizontalAlignment="Right"/><TextBlock x:Name="VersionText" Text="ControlPlus para Windows" Foreground="#607285" FontSize="12" Margin="0,4,0,0"/></StackPanel>
   </Grid>
  </Border>
  <Grid Grid.Row="1"><Grid.ColumnDefinitions><ColumnDefinition Width="212"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
   <Border Background="#2A3B4F"><ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel Margin="25,29">
    <TextBlock Text="Todo listo, paso a paso" Foreground="White" FontSize="18" FontWeight="SemiBold" Margin="0,0,0,28"/>
    <TextBlock x:Name="Step0" Text="1   Preparar el equipo" Foreground="White" FontWeight="SemiBold" Margin="0,0,0,24"/>
    <TextBlock x:Name="Step1" Text="2   Negocio y Administrador" Foreground="#B9CADB" Margin="0,0,0,24"/>
    <TextBlock x:Name="Step2" Text="3   Acceso y respaldos" Foreground="#B9CADB" Margin="0,0,0,24"/>
    <TextBlock x:Name="Step3" Text="4   Revisar e instalar" Foreground="#B9CADB" Margin="0,0,0,40"/>
    <Border BorderBrush="#52677F" BorderThickness="0,1,0,0" Padding="0,18,0,0"><TextBlock Text="Se crea un negocio vacío. Tus datos de otro equipo no se importan ni se reemplazan." Foreground="#D7E0EA" FontSize="13"/></Border>
   </StackPanel></ScrollViewer></Border>
   <ScrollViewer x:Name="BodyScroll" Grid.Column="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
    <Grid Margin="34,28,34,20">
     <StackPanel x:Name="Page0">
      <TextBlock Text="Bienvenido a ControlPlus" Style="{StaticResource Heading}"/>
      <TextBlock Text="Este asistente prepara el programa, crea tu primer Administrador y deja lista la caja. No necesitas escribir comandos." FontSize="16" Foreground="#526172" Margin="0,0,0,22"/>
      <Border Background="White" BorderBrush="#C7D0DA" BorderThickness="1" CornerRadius="8" Padding="20"><StackPanel>
       <TextBlock Text="Antes de comenzar" FontWeight="SemiBold" FontSize="18" Margin="0,0,0,16"/>
       <TextBlock x:Name="PgCheck" Text="Comprobando PostgreSQL 18…" Margin="0,0,0,12"/>
       <TextBlock Text="•   Windows de 64 bits y permiso de Administrador." Margin="0,0,0,12"/>
       <TextBlock Text="•   La carpeta del ZIP debe estar extraída por completo." Margin="0,0,0,12"/>
       <TextBlock Text="•   PostgreSQL 18 se instala con sus opciones automáticamente si hace falta."/>
      </StackPanel></Border>
      <TextBlock Text="El paquete incluye PostgreSQL 18 y sus herramientas. No necesitas instalarlo por separado ni seleccionar componentes." Foreground="#607285" Margin="0,18,0,0"/>
      <TextBlock x:Name="ExistingNotice" Foreground="#A83232" FontWeight="SemiBold" Margin="0,20,0,0"/>
      <TextBlock Text="ControlPlus y su pantalla ya vienen compilados. La operación del negocio funciona localmente, incluso sin Internet." Foreground="#607285" Margin="0,22,0,0"/>
     </StackPanel>
     <StackPanel x:Name="Page1" Visibility="Collapsed">
      <TextBlock Text="Tu negocio y tu primer acceso" Style="{StaticResource Heading}"/>
      <TextBlock Text="Con esta cuenta administrarás ControlPlus. Después podrás crear los demás usuarios." Foreground="#526172" Margin="0,0,0,4"/>
      <TextBlock Text="Nombre del negocio" Style="{StaticResource Label}"/><TextBox x:Name="Business" MaxLength="150"/>
      <TextBlock Text="NIT o documento  ·  opcional" Style="{StaticResource Label}"/><TextBox x:Name="Identification" MaxLength="30"/>
      <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
       <StackPanel><TextBlock Text="Nombre del Administrador" Style="{StaticResource Label}"/><TextBox x:Name="AdminName" MaxLength="150"/></StackPanel>
       <StackPanel Grid.Column="2"><TextBlock Text="Usuario para ingresar" Style="{StaticResource Label}"/><TextBox x:Name="AdminUser" Text="admin" MaxLength="50"/></StackPanel>
      </Grid>
      <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
       <StackPanel><TextBlock Text="Contraseña  ·  4 números" Style="{StaticResource Label}"/><PasswordBox x:Name="AdminPassword" MaxLength="4"/></StackPanel>
       <StackPanel Grid.Column="2"><TextBlock Text="Repite la contraseña" Style="{StaticResource Label}"/><PasswordBox x:Name="AdminConfirm" MaxLength="4"/></StackPanel>
      </Grid>
      <TextBlock Text="Esta contraseña es para entrar a ControlPlus. No es la de PostgreSQL ni la de las copias de respaldo." Foreground="#607285" Margin="0,15,0,0"/>
     </StackPanel>
     <StackPanel x:Name="Page2" Visibility="Collapsed">
      <TextBlock Text="Protege tu instalación" Style="{StaticResource Heading}"/>
      <TextBlock Text="La base se creará en este equipo. Si ya existe una base de ControlPlus, el instalador se detendrá." Foreground="#526172"/>
      <TextBlock x:Name="PgPasswordLabel" Text="Contraseña nueva de PostgreSQL" Style="{StaticResource Label}"/><PasswordBox x:Name="PgPassword" MaxLength="128"/>
      <TextBlock x:Name="PgPasswordHelp" Text="Elige al menos 12 caracteres con mayúscula, minúscula y número. Puedes usar ! @ % _ + . -" Foreground="#607285" FontSize="12" Margin="0,6,0,0"/>
      <StackPanel x:Name="PgConfirmationPanel"><TextBlock Text="Repite la contraseña de PostgreSQL" Style="{StaticResource Label}"/><PasswordBox x:Name="PgConfirm" MaxLength="128"/></StackPanel>
      <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
       <StackPanel><TextBlock Text="Clave de los respaldos" Style="{StaticResource Label}"/><PasswordBox x:Name="BackupPassword" MaxLength="128"/></StackPanel>
       <StackPanel Grid.Column="2"><TextBlock Text="Repite la clave" Style="{StaticResource Label}"/><PasswordBox x:Name="BackupConfirm" MaxLength="128"/></StackPanel>
      </Grid>
      <TextBlock Text="Usa al menos 12 caracteres. Guárdala fuera del computador: permite recuperar tus copias cifradas." Foreground="#607285" FontSize="12" Margin="0,8,0,18"/>
      <CheckBox x:Name="BackupsLater" Content="Elegir las carpetas de respaldo al terminar" IsChecked="True" Foreground="#243142" FontWeight="SemiBold"/>
      <StackPanel x:Name="BackupFolders" Visibility="Collapsed">
       <TextBlock Text="Copia local  ·  USB u otro disco" Style="{StaticResource Label}"/>
       <DockPanel><Button x:Name="BrowseLocal" DockPanel.Dock="Right" Content="Elegir" Padding="10,9" MinWidth="72" Margin="8,0,0,0"/><TextBox x:Name="LocalFolder" MaxLength="400"/></DockPanel>
       <TextBlock Text="Copia externa  ·  carpeta de OneDrive o Google Drive" Style="{StaticResource Label}"/>
       <DockPanel><Button x:Name="BrowseExternal" DockPanel.Dock="Right" Content="Elegir" Padding="10,9" MinWidth="72" Margin="8,0,0,0"/><TextBox x:Name="ExternalFolder" MaxLength="400"/></DockPanel>
      </StackPanel>
     </StackPanel>
     <StackPanel x:Name="Page3" Visibility="Collapsed">
      <TextBlock Text="Revisa antes de instalar" Style="{StaticResource Heading}"/>
      <TextBlock Text="Se creará una instalación nueva con estos datos." Foreground="#526172" Margin="0,0,0,20"/>
      <Border Background="White" BorderBrush="#C7D0DA" BorderThickness="1" CornerRadius="8" Padding="20"><StackPanel>
       <TextBlock Text="NEGOCIO" Foreground="#607285" FontWeight="Bold" FontSize="12"/><TextBlock x:Name="SummaryBusiness" FontSize="21" FontWeight="SemiBold" Margin="0,5,0,20"/>
       <TextBlock Text="ADMINISTRADOR" Foreground="#607285" FontWeight="Bold" FontSize="12"/><TextBlock x:Name="SummaryAdmin" FontSize="16" Margin="0,5,0,20"/>
       <TextBlock Text="DATOS INICIALES" Foreground="#607285" FontWeight="Bold" FontSize="12"/><TextBlock Text="Sin productos, clientes ni ventas. Caja principal lista para abrir tu primer turno." FontSize="16" Margin="0,5,0,20"/>
       <TextBlock Text="RESPALDOS" Foreground="#607285" FontWeight="Bold" FontSize="12"/><TextBlock x:Name="SummaryBackups" FontSize="16" Margin="0,5,0,0"/>
      </StackPanel></Border>
      <TextBlock Text="El proceso puede tardar unos minutos. Mantén esta ventana abierta. Las contraseñas no se muestran en el resumen ni se guardan en el ZIP." Foreground="#607285" Margin="0,20,0,0"/>
     </StackPanel>
     <StackPanel x:Name="Page4" Visibility="Collapsed">
      <TextBlock x:Name="ProgressHeading" Text="Estamos preparando ControlPlus" Style="{StaticResource Heading}"/>
      <TextBlock x:Name="ProgressMessage" Text="Comprobando el paquete y este equipo…" Foreground="#526172" FontSize="16" Margin="0,10,0,24"/>
      <ProgressBar x:Name="Progress" Minimum="0" Maximum="100" Height="10" Foreground="#285EA8" Background="#D9E3EF" BorderThickness="0"/>
      <ListBox x:Name="ProgressSteps" Height="220" Margin="0,22,0,18" Padding="12" BorderBrush="#C7D0DA" Background="White" Foreground="#243142" FontSize="14"/>
      <TextBlock x:Name="FinishMessage" FontSize="16" FontWeight="SemiBold" Margin="0,5,0,18"/>
      <Button x:Name="OpenApplication" Content="Abrir ControlPlus" Visibility="Collapsed" HorizontalAlignment="Left"/>
     </StackPanel>
    </Grid>
   </ScrollViewer>
  </Grid>
  <Border Grid.Row="2" Background="White" BorderBrush="#D8E0E9" BorderThickness="0,1,0,0"><Grid Margin="26,14"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="12"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
   <TextBlock x:Name="FormError" Foreground="#A83232" VerticalAlignment="Center" Margin="0,0,18,0"/>
   <Button x:Name="Back" Grid.Column="1" Content="Atrás" Background="#E8EDF3" Foreground="#243142" Visibility="Collapsed"/>
   <Button x:Name="Next" Grid.Column="3" Content="Comenzar"/>
  </Grid></Border>
 </Grid>
</Window>
'@
$reader = New-Object Xml.XmlNodeReader($xaml)
try { $window = [Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Close() }
$names = @('Root','Logo','VersionText','BodyScroll','Page0','Page1','Page2','Page3','Page4','Step0','Step1','Step2','Step3',
    'PgCheck','ExistingNotice','Business','Identification','AdminName','AdminUser','AdminPassword','AdminConfirm',
    'PgPassword','PgPasswordLabel','PgPasswordHelp','PgConfirm','PgConfirmationPanel','BackupPassword','BackupConfirm','BackupsLater','BackupFolders','BrowseLocal','BrowseExternal','LocalFolder',
    'ExternalFolder','SummaryBusiness','SummaryAdmin','SummaryBackups','ProgressHeading','ProgressMessage','Progress','ProgressSteps',
    'FinishMessage','OpenApplication','FormError','Back','Next')
$ui = @{}
foreach ($name in $names) { $ui[$name] = $window.FindName($name) }
$logoPath = Join-Path $PSScriptRoot 'controlplus-logo.png'
if (-not (Test-Path -LiteralPath $logoPath)) { $logoPath = Join-Path $PSScriptRoot '..\..\frontend\public\controlplus-logo.png' }
if (Test-Path -LiteralPath $logoPath) { $ui.Logo.Source = New-Object Windows.Media.Imaging.BitmapImage([Uri](Resolve-Path -LiteralPath $logoPath).Path) }
$script:page = 0; $script:busy = $false; $script:worker = $null; $script:lineTask = $null; $script:workerCompleted = $false
$script:canInstallHere = $true
. (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')
. (Join-Path $PSScriptRoot 'Install-ControlPlus.PostgreSql.ps1')
. (Join-Path $PSScriptRoot 'Set-ControlPlusBrowser.ps1')
$script:postgresPlan = 'Install'
try {
    if (-not $preview) { $script:postgresPlan = Get-ControlPlusPostgreSqlPlan; $null=Get-ControlPlusEdgePath }
    if ($script:postgresPlan -eq 'Existing') {
        $ui.PgCheck.Text='✓   PostgreSQL 18 disponible. Se conserva su instalación.'
        $ui.PgPasswordLabel.Text='Contraseña actual de PostgreSQL'
        $ui.PgPasswordHelp.Text='La que elegiste al instalar PostgreSQL 18 en este equipo. No se cambiará.'
        $ui.PgConfirmationPanel.Visibility='Collapsed'
    } else { $ui.PgCheck.Text='✓   PostgreSQL 18 incluido. Se instalará automáticamente.' }
    $ui.PgCheck.Foreground='#246B45'
} catch { $ui.PgCheck.Text='Revisa PostgreSQL o Microsoft Edge antes de continuar. No se reemplazará una instalación anterior.'; $ui.PgCheck.Foreground='#A83232'; $script:canInstallHere=$false }
if (-not $preview) {
    if ((Get-Service -Name ControlPlus -ErrorAction SilentlyContinue) -or
        (Test-Path -LiteralPath (Join-Path $env:ProgramData 'ControlPlus\api-secrets.json')) -or
        (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'ControlPlus\api\ControlPlus.Api.exe'))) {
        $ui.ExistingNotice.Text = 'Este equipo ya tiene ControlPlus. Para protegerlo, aquí no se realizará una instalación nueva.'
        $script:canInstallHere = $false
    }
    $manifestPath = Join-Path $PSScriptRoot 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath)) { $ui.ExistingNotice.Text = 'No se encontró el paquete completo. Extrae todo el ZIP y abre Instalar desde esa carpeta.'; $script:canInstallHere = $false }
    else {
        try {
            $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($manifest.productVersion -isnot [string] -or -not (Test-ControlPlusProductVersion $manifest.productVersion)) {
                throw 'Versión del producto no válida.'
            }
            $ui.VersionText.Text = 'ControlPlus ' + $manifest.productVersion + ' · Windows 64 bits'
            $window.Title = 'Instalar ControlPlus ' + $manifest.productVersion
        }
        catch { $ui.ExistingNotice.Text = 'No se pudo comprobar la versión del paquete.'; $script:canInstallHere = $false }
    }
}
$ui.Next.IsEnabled = $script:canInstallHere

function Show-InstallerPage([int]$Page) {
    $script:page = $Page
    for ($i=0; $i -le 4; $i++) { $ui['Page'+$i].Visibility = $(if ($i -eq $Page) { 'Visible' } else { 'Collapsed' }) }
    for ($i=0; $i -lt 4; $i++) { $ui['Step'+$i].Foreground = $(if ($i -eq [Math]::Min($Page,3)) { 'White' } else { '#B9CADB' }); $ui['Step'+$i].FontWeight = $(if ($i -eq [Math]::Min($Page,3)) { 'SemiBold' } else { 'Normal' }) }
    $ui.Back.Visibility = $(if ($Page -ge 1 -and $Page -le 3) { 'Visible' } else { 'Collapsed' })
    $ui.Next.Content = $(if ($Page -eq 0) { 'Comenzar' } elseif ($Page -eq 3) { 'Instalar ControlPlus' } elseif ($Page -eq 4) { 'Cerrar' } else { 'Continuar' })
    $ui.FormError.Text = ''; $ui.BodyScroll.ScrollToTop()
    if ($Page -eq 3) {
        $ui.SummaryBusiness.Text = $ui.Business.Text.Trim()
        $ui.SummaryAdmin.Text = $ui.AdminName.Text.Trim() + '  ·  usuario ' + $ui.AdminUser.Text.Trim()
        $ui.SummaryBackups.Text = $(if ($ui.BackupsLater.IsChecked) { 'La clave queda lista. Elegirás las carpetas en Soporte y continuidad antes de comenzar a vender.' } else { 'Copia local y externa en las carpetas que elegiste.' })
    }
}

function Clear-InstallerSecrets {
    foreach ($name in @('AdminPassword','AdminConfirm','PgPassword','PgConfirm','BackupPassword','BackupConfirm')) { $ui[$name].Clear() }
}

function Test-InstallerForm([int]$Page) {
    if ($Page -eq 1) {
        if ([string]::IsNullOrWhiteSpace($ui.Business.Text)) { $ui.FormError.Text='Escribe el nombre del negocio.'; $ui.Business.Focus() | Out-Null; return $false }
        if ([string]::IsNullOrWhiteSpace($ui.AdminName.Text)) { $ui.FormError.Text='Escribe el nombre del Administrador.'; $ui.AdminName.Focus() | Out-Null; return $false }
        if ($ui.AdminUser.Text.Trim() -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{2,49}$') { $ui.FormError.Text='El usuario debe tener de 3 a 50 letras, números, punto, guion o guion bajo.'; $ui.AdminUser.Focus() | Out-Null; return $false }
        if ($ui.AdminPassword.Password -notmatch '^[0-9]{4}$') { $ui.FormError.Text='La contraseña de ControlPlus debe tener 4 números.'; $ui.AdminPassword.Focus() | Out-Null; return $false }
        if ($ui.AdminPassword.Password -cne $ui.AdminConfirm.Password) { $ui.FormError.Text='Las contraseñas del Administrador no coinciden.'; $ui.AdminConfirm.Focus() | Out-Null; return $false }
    }
    if ($Page -eq 2) {
        if ([string]::IsNullOrWhiteSpace($ui.PgPassword.Password)) { $ui.FormError.Text='Escribe la contraseña de PostgreSQL de este equipo.'; $ui.PgPassword.Focus() | Out-Null; return $false }
        if ($script:postgresPlan -eq 'Install') {
            try { Assert-ControlPlusPostgreSqlPassword $ui.PgPassword.Password $ui.PgConfirm.Password }
            catch { $ui.FormError.Text='Revisa la contraseña de PostgreSQL: al menos 12 caracteres, mayúscula, minúscula, número y ambas iguales.'; $ui.PgPassword.Focus() | Out-Null; return $false }
        }
        if ($ui.BackupPassword.Password.Length -lt 12) { $ui.FormError.Text='La clave de respaldos debe tener al menos 12 caracteres.'; $ui.BackupPassword.Focus() | Out-Null; return $false }
        if ($ui.BackupPassword.Password -cne $ui.BackupConfirm.Password) { $ui.FormError.Text='Las claves de respaldos no coinciden.'; $ui.BackupConfirm.Focus() | Out-Null; return $false }
        if (-not $ui.BackupsLater.IsChecked -and ([string]::IsNullOrWhiteSpace($ui.LocalFolder.Text) -or [string]::IsNullOrWhiteSpace($ui.ExternalFolder.Text))) { $ui.FormError.Text='Elige ambas carpetas o deja su configuración para después.'; return $false }
    }
    return $true
}

function Start-InstallerWorker {
    if ($preview -or -not $script:canInstallHere) { return }
    $request = @{
        EstablishmentName=$ui.Business.Text.Trim(); Identification=$ui.Identification.Text.Trim()
        AdminUserName=$ui.AdminUser.Text.Trim(); AdminDisplayName=$ui.AdminName.Text.Trim()
        AdminPassword=$ui.AdminPassword.Password; AdminPasswordConfirmation=$ui.AdminConfirm.Password
        PostgresPassword=$ui.PgPassword.Password; PostgresPasswordConfirmation=$ui.PgConfirm.Password; BackupPassphrase=$ui.BackupPassword.Password
        BackupPassphraseConfirmation=$ui.BackupConfirm.Password; LocalBackupPath=$ui.LocalFolder.Text.Trim()
        ExternalBackupPath=$ui.ExternalFolder.Text.Trim(); ConfigureBackupsLater=[bool]$ui.BackupsLater.IsChecked
    }
    try {
        $workerFile=Join-Path $PSScriptRoot 'Install-ControlPlus.Worker.ps1'
        if (-not (Test-Path -LiteralPath $workerFile)) { throw 'No se encontró el trabajador del paquete.' }
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $info.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+$workerFile+'" -PackageDirectory "'+$PSScriptRoot+'"'
        $info.WorkingDirectory=$PSScriptRoot; $info.UseShellExecute=$false; $info.CreateNoWindow=$true
        $info.RedirectStandardInput=$true; $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
        $info.StandardOutputEncoding=New-Object Text.UTF8Encoding($false)
        $script:worker=New-Object Diagnostics.Process; $script:worker.StartInfo=$info
        if (-not $script:worker.Start()) { throw 'No se pudo iniciar el trabajador.' }
        $script:errorTask=$script:worker.StandardError.ReadToEndAsync()
        $script:lineTask=$script:worker.StandardOutput.ReadLineAsync()
        $requestBytes=[Text.Encoding]::UTF8.GetBytes(($request | ConvertTo-Json -Compress))
        try { $script:worker.StandardInput.BaseStream.Write($requestBytes,0,$requestBytes.Length); $script:worker.StandardInput.BaseStream.Flush() }
        finally { [Array]::Clear($requestBytes,0,$requestBytes.Length); $requestBytes=$null }
        $script:worker.StandardInput.Close()
        $script:busy=$true; $ui.Next.IsEnabled=$false; $ui.Back.IsEnabled=$false
        Clear-InstallerSecrets; Show-InstallerPage 4; $script:timer.Start()
    }
    catch { $ui.FormError.Text='No se pudo iniciar el instalador. Extrae de nuevo el ZIP completo y vuelve a abrir Instalar.' }
    finally { if ($request) { $request.Clear() }; $request=$null }
}

$script:timer=New-Object Windows.Threading.DispatcherTimer
$script:timer.Interval=[TimeSpan]::FromMilliseconds(150)
$script:timer.Add_Tick({
    try {
        $readCount=0
        while ($script:lineTask -and $script:lineTask.IsCompleted -and $readCount -lt 50) {
            $line=$script:lineTask.Result; $readCount++
            if ($null -eq $line) { $script:lineTask=$null; break }
            try {
                $event=$line | ConvertFrom-Json
                if ($event.type -eq 'progress') {
                    $ui.ProgressMessage.Text=[string]$event.message
                    $ui.Progress.Value=[Math]::Max(0,[Math]::Min(100,[double]$event.percent))
                    [void]$ui.ProgressSteps.Items.Add([string]$event.message)
                    $ui.ProgressSteps.ScrollIntoView($ui.ProgressSteps.Items[$ui.ProgressSteps.Items.Count-1])
                }
                elseif ($event.type -eq 'completed') {
                    $script:workerCompleted=$true; $ui.Progress.Value=100
                    $ui.ProgressHeading.Text='ControlPlus está instalado'; $ui.ProgressMessage.Text='El programa, el Administrador y la caja están listos.'
                    $ui.FinishMessage.Foreground='#246B45'
                    $ui.FinishMessage.Text=$(if ($ui.BackupsLater.IsChecked) { 'Antes de vender, elige tus carpetas y activa las copias en Soporte y continuidad.' } else { 'Revisa la impresora y comprueba tu primera copia de respaldo.' })
                    $ui.OpenApplication.Visibility='Visible'
                }
                elseif ($event.type -eq 'error') { $ui.FinishMessage.Foreground='#A83232'; $ui.FinishMessage.Text=[string]$event.message }
            } catch { }
            $script:lineTask=$script:worker.StandardOutput.ReadLineAsync()
        }
        if ($script:worker -and $script:worker.HasExited -and -not $script:lineTask) {
            $script:timer.Stop(); $script:busy=$false; $ui.Next.IsEnabled=$true
            if (-not $script:workerCompleted) {
                $ui.ProgressHeading.Text='La instalación no terminó'
                $ui.ProgressMessage.Text='Se detuvo la preparación. No se reemplazó una instalación existente.'
                if ([string]::IsNullOrWhiteSpace($ui.FinishMessage.Text)) { $ui.FinishMessage.Text='Revisa los requisitos y solicita soporte con el paso indicado. Conserva los archivos de una instalación incompleta.'; $ui.FinishMessage.Foreground='#A83232' }
            }
        }
    }
    catch { $script:timer.Stop(); $script:busy=$false; $ui.Next.IsEnabled=$true; $ui.FinishMessage.Text='No se pudo leer el resultado del instalador. Conserva esta instalación y solicita soporte.'; $ui.FinishMessage.Foreground='#A83232' }
})
$ui.Next.Add_Click({
    if ($script:page -eq 4) { if (-not $script:busy) { $window.Close() }; return }
    if (-not (Test-InstallerForm $script:page)) { return }
    if ($script:page -eq 3) { Start-InstallerWorker; return }
    Show-InstallerPage ($script:page+1)
})
$ui.Back.Add_Click({ if (-not $script:busy -and $script:page -gt 0) { Show-InstallerPage ($script:page-1) } })
$ui.BackupsLater.Add_Click({ $ui.BackupFolders.Visibility=$(if ($ui.BackupsLater.IsChecked) { 'Collapsed' } else { 'Visible' }) })
function Select-InstallerFolder($Field) {
    $dialog=New-Object Windows.Forms.FolderBrowserDialog
    try { $dialog.Description='Elige la carpeta de respaldo'; if ($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $Field.Text=$dialog.SelectedPath } }
    finally { $dialog.Dispose() }
}
$ui.BrowseLocal.Add_Click({ Select-InstallerFolder $ui.LocalFolder })
$ui.BrowseExternal.Add_Click({ Select-InstallerFolder $ui.ExternalFolder })
$ui.OpenApplication.Add_Click({ Open-ControlPlusBrowser })
$window.Add_Closing({ param($sender,$eventArgs)
    if ($script:busy) { $eventArgs.Cancel=$true; [Windows.MessageBox]::Show('Espera a que termine la preparación. No cierres el instalador mientras está trabajando.', 'ControlPlus') | Out-Null }
    else { Clear-InstallerSecrets; $script:timer.Stop(); if ($script:worker) { $script:worker.Dispose() } }
})

if ($preview) {
    $previewPath=[IO.Path]::GetFullPath($PreviewOutputDirectory)
    $tempRoot=[IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')+'\'
    if (-not $previewPath.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw 'Las vistas previas deben quedar en una carpeta temporal propia.' }
    New-Item -ItemType Directory -Path $previewPath -Force | Out-Null
    $previewManifest = Join-Path $PSScriptRoot 'manifest.json'
    if (Test-Path -LiteralPath $previewManifest -PathType Leaf) {
        $previewVersion = (Get-Content -LiteralPath $previewManifest -Raw -Encoding UTF8 | ConvertFrom-Json).productVersion
        if (-not (Test-ControlPlusProductVersion $previewVersion)) { throw 'La vista previa requiere una versión del producto válida.' }
    }
    else { $previewVersion = Get-ControlPlusPackageProductVersion (Join-Path $PSScriptRoot '..\..\frontend') }
    $ui.VersionText.Text='ControlPlus ' + $previewVersion + ' · Vista previa, sin instalación'
    $window.Title='Instalar ControlPlus ' + $previewVersion
    $ui.Business.Text='Mi tienda'; $ui.AdminName.Text='Administrador de la tienda'
    $ui.AdminPassword.Password='8173'; $ui.AdminConfirm.Password='8173'
    $ui.PgPassword.Password='VistaPrevia2026'; $ui.PgConfirm.Password='VistaPrevia2026'; $ui.BackupPassword.Password='ClaveSoloDeVistaPrevia'; $ui.BackupConfirm.Password='ClaveSoloDeVistaPrevia'
    for ($previewPage=0; $previewPage -lt 4; $previewPage++) {
        Show-InstallerPage $previewPage
        $ui.Root.Width=980; $ui.Root.Height=740
        $ui.Root.Measure((New-Object Windows.Size(980,740)))
        $ui.Root.Arrange((New-Object Windows.Rect(0,0,980,740))); $ui.Root.UpdateLayout()
        $bitmap=New-Object Windows.Media.Imaging.RenderTargetBitmap(1960,1480,192,192,[Windows.Media.PixelFormats]::Pbgra32)
        $bitmap.Render($ui.Root); $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream=[IO.File]::Create((Join-Path $previewPath ('instalacion-'+($previewPage+1)+'.png')))
        try { $encoder.Save($stream) } finally { $stream.Dispose() }
    }
    Clear-InstallerSecrets
    Write-Output 'INSTALLER_PREVIEW_OK'
    return
}
$workArea = [Windows.SystemParameters]::WorkArea
$window.MinWidth = [Math]::Min(680,$workArea.Width)
$window.MinHeight = [Math]::Min(500,$workArea.Height)
$window.Width = [Math]::Min(980,$workArea.Width)
$window.Height = [Math]::Min(780,$workArea.Height)
[void]$window.ShowDialog()
