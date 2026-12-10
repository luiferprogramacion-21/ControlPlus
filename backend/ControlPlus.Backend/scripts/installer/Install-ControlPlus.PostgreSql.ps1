#requires -Version 5.1
# Solo funciones; cargar este archivo no instala dependencias ni consulta bases de datos.

function Get-ControlPlusPostgreSqlPlan {
    $prefix = Join-Path $env:ProgramFiles 'PostgreSQL\18'
    $service = Get-Service -Name postgresql-x64-18 -ErrorAction SilentlyContinue
    $hasDirectory = Test-Path -LiteralPath $prefix
    $registry = Test-Path -LiteralPath 'HKLM:\SOFTWARE\PostgreSQL\Installations\postgresql-x64-18'
    if ($service -and $hasDirectory) {
        if ($service.Status -ne 'Running') { throw 'PostgreSQL 18 ya existe, pero su servicio está detenido. Solicite revisión antes de instalar.' }
        foreach ($file in @('psql.exe','pg_dump.exe','pg_restore.exe')) {
            if (-not (Test-Path -LiteralPath (Join-Path $prefix ('bin\' + $file)) -PathType Leaf)) {
                throw 'PostgreSQL 18 ya existe, pero está incompleto. Solicite revisión antes de instalar.'
            }
        }
        $serviceImage = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\postgresql-x64-18' -Name ImagePath -ErrorAction Stop).ImagePath
        if ($serviceImage -notmatch ('(?i)' + [regex]::Escape((Join-Path $prefix 'bin\pg_ctl.exe')))) {
            throw 'El servicio PostgreSQL 18 utiliza otra ubicación. Solicite revisión antes de instalar.'
        }
        return 'Existing'
    }
    if ($service -or $hasDirectory -or $registry) { throw 'Hay archivos o registro de PostgreSQL 18 de una preparación anterior. Se conservaron; solicite revisión.' }
    if (Get-NetTCPConnection -LocalPort 5432 -State Listen -ErrorAction SilentlyContinue) {
        throw 'El puerto 5432 está ocupado. No se instalará ni modificará PostgreSQL en este equipo.'
    }
    if (Get-Service -Name 'postgresql*' -ErrorAction SilentlyContinue) {
        throw 'Este equipo tiene otra instalación de PostgreSQL. Solicite revisión antes de instalar ControlPlus.'
    }
    return 'Install'
}

function Assert-ControlPlusPostgreSqlPassword {
    param([string]$Password,[string]$Confirmation)
    # Evitar ambigüedad en el formato key=value del optionfile de InstallBuilder.
    if ($Password.Length -lt 12 -or $Password.Length -gt 128) { throw 'La contraseña de PostgreSQL debe tener entre 12 y 128 caracteres.' }
    if ($Password -cmatch '[^A-Za-z0-9!@%_+.-]') { throw 'La contraseña de PostgreSQL contiene un carácter no permitido. Usa letras de A a Z, números o los símbolos ! @ % _ + . - sin espacios.' }
    if ($Password -cnotmatch '[A-Z]') { throw 'Añade una mayúscula a la contraseña de PostgreSQL.' }
    if ($Password -cnotmatch '[a-z]') { throw 'Añade una minúscula a la contraseña de PostgreSQL.' }
    if ($Password -notmatch '[0-9]') { throw 'Añade un número a la contraseña de PostgreSQL.' }
    if ($Password -cne $Confirmation) { throw 'La confirmación de PostgreSQL no coincide. Vuelve a escribirla.' }
}

function Assert-ControlPlusPostgreSqlPayload {
    param([string]$PackageDirectory,$Dependency)
    if ($null -eq $Dependency -or $Dependency.version -cne '18.7-2' -or
        $Dependency.packagePath -cne 'dependencies/postgresql-18.7-2-windows-x64.exe' -or
        $Dependency.sha256 -cne '6931c6d04e57c2440bc551365958db91e79b2b041f4f221adc300a8069bb52d2') {
        throw 'El paquete no contiene la dependencia PostgreSQL aprobada.'
    }
    $installer = Assert-ControlPlusInstallerPlainPath (Join-Path $PackageDirectory $Dependency.packagePath)
    if (-not (Test-Path -LiteralPath $installer -PathType Leaf) -or
        (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ine $Dependency.sha256) {
        throw 'La dependencia PostgreSQL no coincide con su huella oficial. Descargue nuevamente el ZIP completo.'
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $installer
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(?i)EnterpriseDB') {
        throw 'No se pudo validar la firma del instalador oficial de PostgreSQL.'
    }
    return $installer
}

function New-ControlPlusPostgreSqlOptions {
    param([string]$Prefix,[string]$Password)
    return @(
        'mode=unattended','unattendedmodeui=none','installer-language=es',
        ('prefix='+$Prefix),('datadir='+(Join-Path $Prefix 'data')),
        'serverport=5432','servicename=postgresql-x64-18','superaccount=postgres',
        ('superpassword='+$Password),('servicepassword='+$Password),
        'enable-components=server,commandlinetools','disable-components=pgAdmin,stackbuilder',
        'install_runtimes=1','create_shortcuts=0','debuglevel=0'
    ) -join [Environment]::NewLine
}

function Install-ControlPlusPostgreSqlDependency {
    param([string]$PackageDirectory,$Dependency,[string]$Password,[string]$Confirmation)
    if ((Get-ControlPlusPostgreSqlPlan) -ne 'Install') { throw 'PostgreSQL cambió durante la preparación. No se modificó la instalación anterior.' }
    Assert-ControlPlusPostgreSqlPassword $Password $Confirmation
    $installer = Assert-ControlPlusPostgreSqlPayload $PackageDirectory $Dependency
    $privateRoot = Assert-ControlPlusInstallerPlainPath (Join-Path $env:ProgramData ('ControlPlus-Setup-' + [guid]::NewGuid().ToString('N')))
    $prefix = Assert-ControlPlusInstallerPlainPath (Join-Path $env:ProgramFiles 'PostgreSQL\18')
    $optionPath = Join-Path $privateRoot 'postgresql.options'
    $process = $null; $options = $null
    try {
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true,$false)
        foreach ($sidText in @('S-1-5-18','S-1-5-32-544')) {
            $sid = New-Object Security.Principal.SecurityIdentifier($sidText)
            $rule = New-Object Security.AccessControl.FileSystemAccessRule($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow')
            $acl.AddAccessRule($rule)
        }
        [void][IO.Directory]::CreateDirectory($privateRoot,$acl)
        $options = New-ControlPlusPostgreSqlOptions $prefix $Password
        [IO.File]::WriteAllText($optionPath,$options,(New-Object Text.UTF8Encoding($false)))
        $process = New-ControlPlusInstallerProcess -FilePath $installer -Arguments @('--optionfile',$optionPath,
            '--debugtrace',(Join-Path $privateRoot 'installation.log')) -WorkingDirectory $privateRoot
        $process.StartInfo.EnvironmentVariables['TEMP']=$privateRoot
        $process.StartInfo.EnvironmentVariables['TMP']=$privateRoot
        if (-not $process.Start()) { throw 'No se pudo iniciar el instalador oficial de PostgreSQL.' }
        $stdout=$process.StandardOutput.ReadToEndAsync(); $stderr=$process.StandardError.ReadToEndAsync()
        $process.StandardInput.Close()
        # Nunca matar el instalador a mitad de una instalación de servicio.
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) { throw 'No terminó la instalación automática de PostgreSQL. Se conservaron sus archivos para revisión.' }
        $null=$stdout.GetAwaiter().GetResult(); $null=$stderr.GetAwaiter().GetResult()
        if ((Get-ControlPlusPostgreSqlPlan) -ne 'Existing') { throw 'PostgreSQL no confirmó su servicio. Solicite revisión antes de reintentar.' }
    }
    finally {
        $options=$null; $Password=$null; $Confirmation=$null
        if ($process) { $process.Dispose() }
        $resolved=[IO.Path]::GetFullPath($privateRoot)
        if ((Split-Path -Parent $resolved) -ieq ([IO.Path]::GetFullPath($env:ProgramData).TrimEnd('\')) -and
            (Split-Path -Leaf $resolved) -cmatch '^ControlPlus-Setup-[a-f0-9]{32}$' -and (Test-Path -LiteralPath $resolved)) {
            Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
        }
    }
}
