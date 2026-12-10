#requires -Version 5.1
# Estado de la pantalla con controles ficticios: no abre ventanas, procesos ni PostgreSQL.
$guiPath = Join-Path $PSScriptRoot 'Show-ControlPlusInstaller.ps1'
$tokens = $null; $parseErrors = $null
$guiAst = [Management.Automation.Language.Parser]::ParseFile($guiPath, [ref]$tokens, [ref]$parseErrors)
if (@($parseErrors).Count -ne 0) { throw 'La pantalla de instalación tiene errores de sintaxis.' }
$functionNames = @('Get-InstallerRecoveryPath','Update-InstallerButtons','Reset-PostgresAccessCheck','Get-PostgresConnectionMessage',
    'Receive-PostgresCheckEvent','Complete-PostgresAccessCheck')
foreach ($definition in $guiAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($functionNames -contains $definition.Name) { . ([scriptblock]::Create($definition.Extent.Text)) }
}

Describe 'Comprobación de PostgreSQL existente en la pantalla' {
    BeforeEach {
        $script:ui = @{}
        foreach ($name in @('Back','CheckPostgres','Next','PgConnectionStatus','FormError')) {
            $script:ui[$name] = [pscustomobject]@{ IsEnabled=$true; Content=''; Text=''; Foreground='' }
        }
        $script:page=2; $script:busy=$false; $script:canInstallHere=$true; $script:postgresPlan='Existing'
        $script:postgresCheckBusy=$false; $script:postgresAccessChecked=$false
        $script:postgresCheckRevision=2; $script:postgresCheckAttemptRevision=2
        $script:postgresCheckResponseValid=$false; $script:postgresCheckProtocolInvalid=$false
        $script:postgresCheckErrorCode=''; $script:workerCompleted=$false
    }

    It 'Impide continuar antes de confirmar el acceso y permite comprobarlo' {
        Update-InstallerButtons
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.CheckPostgres.IsEnabled | Should Be $true
    }

    It 'Activa Abrir recuperación con la estructura del ZIP incluso si la instalación nueva está bloqueada' {
        $root = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'paquete')).FullName
        Get-InstallerRecoveryPath $root | Should BeNullOrEmpty
        New-Item -ItemType Directory -Path (Join-Path $root 'recovery') | Out-Null
        $file = (New-Item -ItemType File -Path (Join-Path $root 'recovery\Show-ControlPlusRecovery.ps1')).FullName
        (Get-InstallerRecoveryPath $root) | Should Be $file
        $script:page=0; $script:canInstallHere=$false; $script:canRecoverHere=[bool](Get-InstallerRecoveryPath $root)
        $script:ui.RecoverInstallation=[pscustomobject]@{IsChecked=$true}
        Update-InstallerButtons
        $script:ui.Next.IsEnabled | Should Be $true
        $script:ui.Next.Content | Should Be 'Abrir recuperación'
    }

    It 'Permite continuar solo con respuesta de PostgreSQL 18 y salida correcta' {
        Receive-PostgresCheckEvent ([pscustomobject]@{type='postgres-checked';code='POSTGRES_CONNECTION_OK';serverMajorVersion=18})
        Complete-PostgresAccessCheck 0
        $script:postgresAccessChecked | Should Be $true
        $script:ui.Next.IsEnabled | Should Be $true
        $script:ui.PgConnectionStatus.Text | Should Match 'Acceso confirmado'
        $script:workerCompleted | Should Be $false
    }

    It 'Invalida el acceso confirmado cuando cambia la contraseña' {
        $script:postgresAccessChecked=$true
        Reset-PostgresAccessCheck
        $script:postgresCheckRevision | Should Be 3
        $script:postgresAccessChecked | Should Be $false
        $script:ui.Next.IsEnabled | Should Be $false
    }

    It 'Descarta un resultado anterior si la contraseña cambió durante la comprobación' {
        $script:postgresCheckBusy=$true
        Reset-PostgresAccessCheck
        Receive-PostgresCheckEvent ([pscustomobject]@{type='postgres-checked';code='POSTGRES_CONNECTION_OK';serverMajorVersion=18})
        Complete-PostgresAccessCheck 0
        $script:postgresAccessChecked | Should Be $false
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.PgConnectionStatus.Text | Should Match 'Cambiaste la contraseña'
    }

    It 'No confunde un completed de instalación con una conexión confirmada' {
        Receive-PostgresCheckEvent ([pscustomobject]@{type='completed';code='POSTGRES_CONNECTION_OK';serverMajorVersion=18})
        Complete-PostgresAccessCheck 0
        $script:postgresAccessChecked | Should Be $false
        $script:ui.Next.IsEnabled | Should Be $false
        $script:workerCompleted | Should Be $false
    }

    It 'Rechaza una respuesta de otra versión aunque el proceso termine sin error' {
        Receive-PostgresCheckEvent ([pscustomobject]@{type='postgres-checked';code='POSTGRES_CONNECTION_OK';serverMajorVersion=17})
        Complete-PostgresAccessCheck 0
        $script:postgresAccessChecked | Should Be $false
        $script:ui.Next.IsEnabled | Should Be $false
    }

    It 'No acepta un éxito parcial si el proceso termina con error' {
        Receive-PostgresCheckEvent ([pscustomobject]@{type='postgres-checked';code='POSTGRES_CONNECTION_OK';serverMajorVersion=18})
        Complete-PostgresAccessCheck 1
        $script:postgresAccessChecked | Should Be $false
        $script:ui.Next.IsEnabled | Should Be $false
    }

    It 'Muestra una explicación fija y nunca el mensaje privado de una herramienta' {
        Receive-PostgresCheckEvent ([pscustomobject]@{type='error';code='POSTGRES_CONNECTION_FAILED';message='Dato privado ficticio de una herramienta'})
        Complete-PostgresAccessCheck 1
        $script:ui.PgConnectionStatus.Text | Should Match 'Comprueba la contraseña actual'
        $script:ui.PgConnectionStatus.Text | Should Not Match 'Dato privado ficticio'
        $script:ui.Next.IsEnabled | Should Be $false
    }

    It 'Mantiene disponibles los pasos de una instalación nueva sin exigir una comprobación previa' {
        $script:postgresPlan='Install'
        Update-InstallerButtons
        $script:ui.Next.IsEnabled | Should Be $true
    }

    It 'Bloquea los botones de avance durante la comprobación y durante la instalación' {
        $script:postgresAccessChecked=$true; $script:postgresCheckBusy=$true
        Update-InstallerButtons
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.Back.IsEnabled | Should Be $false
        $script:ui.CheckPostgres.IsEnabled | Should Be $false
        $script:postgresCheckBusy=$false; $script:busy=$true
        Update-InstallerButtons
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.CheckPostgres.IsEnabled | Should Be $false
    }
}
