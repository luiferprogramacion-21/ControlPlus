#requires -Version 5.1
# Pruebas sobre carpetas ficticias. Las operaciones de servicio, registro y salud están simuladas.
. (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')
. (Join-Path $PSScriptRoot 'Install-ControlPlus.PublishedService.ps1')
. (Join-Path $PSScriptRoot 'SetupMaintenance.ps1')

Describe 'Actualización de la aplicación publicada' {
    BeforeEach {
        Mock Enable-ControlPlusUpdatedRecovery {}
        $script:previousProgramFiles=$env:ProgramFiles
        $script:previousProgramData=$env:ProgramData
        $env:ProgramFiles=(New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))).FullName
        $env:ProgramData=Join-Path $env:ProgramFiles 'datos-ficticios'
        $script:api=Join-Path $env:ProgramFiles 'ControlPlus\api'
        $script:package=Join-Path $env:ProgramFiles 'paquete'
        New-Item -ItemType Directory -Path $script:api,(Join-Path $script:package 'api') -Force | Out-Null
        Set-Content (Join-Path $script:api 'anterior.txt') 'anterior'
        Set-Content (Join-Path $script:package 'api\nueva.txt') 'nueva'
        Mock Read-ControlPlusInstallerManifest { @{productVersion='01.02.00';expectedMigrations=@('m1')} }
        Mock Get-CimInstance { [pscustomobject]@{State='Running';PathName=(Join-Path $script:api 'ControlPlus.Api.exe')} }
        Mock Assert-ControlPlusPublishedConfiguration {}
        Mock Get-ControlPlusInstalledRelease { [pscustomobject]@{code='RECOVERY_INFO_OK';productVersion='01.01.03';expectedMigrations=@('m1')} }
        Mock Stop-Service {}
        Mock Start-Service {}
        Mock Wait-ControlPlusPublishedHttp { @{Content='{"version":"01.02.00"}'} }
        Mock Register-ControlPlusApplication {}
    }
    AfterEach { $env:ProgramFiles=$script:previousProgramFiles; $env:ProgramData=$script:previousProgramData }
    It 'Reinstala tras desinstalar usando la configuración conservada y verificando el historial' {
        Move-Item -LiteralPath $script:api -Destination (Join-Path $env:ProgramFiles 'binarios-apartados')
        $data=New-Item -ItemType Directory -Path (Join-Path $env:ProgramData 'ControlPlus') -Force
        Set-Content (Join-Path $data.FullName 'api-secrets.json') '{"ConnectionStrings":{"ControlPlusBackup":"Host=127.0.0.1;Database=controlplus;Username=controlplus_backup;Password=ficticia"}}'
        Mock Get-CimInstance { $null }
        Mock Invoke-ControlPlusInstallerPgProcess { 'm1' }
        Mock Install-ControlPlusPublishedService {}
        Update-ControlPlusPublishedApplication $script:package
        Assert-MockCalled Install-ControlPlusPublishedService -Times 1 -Exactly -Scope It
        Assert-MockCalled Register-ControlPlusApplication -Times 1 -Exactly -Scope It
    }
    It 'Cambia los binarios, verifica la salud y registra la versión' {
        Update-ControlPlusPublishedApplication $script:package
        (Test-Path (Join-Path $script:api 'nueva.txt')) | Should Be $true
        Assert-MockCalled Register-ControlPlusApplication -Times 1 -Exactly -Scope It
    }
    It 'Repone el directorio anterior si el servicio nuevo no responde' {
        Mock Wait-ControlPlusPublishedHttp { throw 'salud fallida' }
        { Update-ControlPlusPublishedApplication $script:package } | Should Throw
        (Test-Path (Join-Path $script:api 'anterior.txt')) | Should Be $true
        (Test-Path (Join-Path $script:api 'nueva.txt')) | Should Be $false
        Assert-MockCalled Start-Service -Times 2 -Exactly -Scope It
    }
    It 'Exige compatibilidad del historial antes de detener el servicio' {
        Mock Get-ControlPlusInstalledRelease { [pscustomobject]@{code='RECOVERY_INFO_OK';productVersion='01.01.03';expectedMigrations=@('otra')} }
        { Update-ControlPlusPublishedApplication $script:package } | Should Throw
        Assert-MockCalled Stop-Service -Times 0 -Exactly -Scope It
    }
}
