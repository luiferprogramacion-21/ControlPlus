#requires -Version 5.1
# Pruebas Pester sin instalación, registro real, servicios ni conexiones.
. (Join-Path $PSScriptRoot 'Install-ControlPlus.PostgreSql.ps1')
. (Join-Path $PSScriptRoot 'Set-ControlPlusBrowser.ps1')

Describe 'Selección conservadora de PostgreSQL' {
    BeforeEach {
        $script:pgState='Fresh'
        Mock Get-Service {
            if ($Name -eq 'postgresql-x64-18' -and $script:pgState -in @('Existing','Stopped','MissingTools','WrongPath')) {
                return [pscustomobject]@{Status=$(if($script:pgState -eq 'Stopped'){'Stopped'}else{'Running'})}
            }
            if ($Name -eq 'postgresql*' -and $script:pgState -eq 'OtherVersion') { return [pscustomobject]@{Status='Running'} }
        }
        Mock Test-Path {
            if ($LiteralPath -like '*\PostgreSQL\18') { return ($script:pgState -in @('Existing','Stopped','MissingTools','WrongPath','OrphanDirectory')) }
            if ($LiteralPath -like '*\postgresql-x64-18') { return ($script:pgState -eq 'OrphanRegistry') }
            if ($LiteralPath -like '*\bin\*') { return ($script:pgState -ne 'MissingTools') }
            return $false
        }
        Mock Get-ItemProperty { return [pscustomobject]@{ImagePath=$(if($script:pgState -eq 'WrongPath'){'D:\another\pg_ctl.exe'}else{'"C:\Program Files\PostgreSQL\18\bin\pg_ctl.exe" runservice'})} }
        Mock Get-NetTCPConnection { if ($script:pgState -eq 'OccupiedPort') { return [pscustomobject]@{LocalPort=5432} } }
    }
    It 'Instala solo en un destino nuevo y libre' { (Get-ControlPlusPostgreSqlPlan) | Should Be 'Install' }
    It 'Conserva PostgreSQL completo en ejecución' { $script:pgState='Existing'; (Get-ControlPlusPostgreSqlPlan) | Should Be 'Existing' }
    It 'Rechaza servicio detenido' { $script:pgState='Stopped'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
    It 'Rechaza herramientas incompletas' { $script:pgState='MissingTools'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
    It 'Rechaza servicio en otra ruta' { $script:pgState='WrongPath'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
    It 'Conserva directorio previo sin servicio' { $script:pgState='OrphanDirectory'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
    It 'Conserva registro previo sin servicio' { $script:pgState='OrphanRegistry'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
    It 'Rechaza puerto ocupado' { $script:pgState='OccupiedPort'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
    It 'No actualiza otra versión instalada' { $script:pgState='OtherVersion'; { Get-ControlPlusPostgreSqlPlan } | Should Throw }
}

Describe 'Opciones y credenciales de PostgreSQL' {
    It 'Acepta una contraseña larga y confirmada' { { Assert-ControlPlusPostgreSqlPassword 'ClaveTemporal2026!' 'ClaveTemporal2026!' } | Should Not Throw }
    It 'Rechaza confirmación distinta' { { Assert-ControlPlusPostgreSqlPassword 'ClaveTemporal2026!' 'Diferente2026!' } | Should Throw }
    It 'Rechaza PIN corto' { { Assert-ControlPlusPostgreSqlPassword '1234' '1234' } | Should Throw }
    It 'Rechaza inyección de otra opción por salto de línea' { $bad="ClaveTemporal2026"+[char]10+'serverport=9999'; { Assert-ControlPlusPostgreSqlPassword $bad $bad } | Should Throw }
    It 'Rechaza caracteres ambiguos del archivo de opciones' { { Assert-ControlPlusPostgreSqlPassword 'Clave=Temporal2026' 'Clave=Temporal2026' } | Should Throw }
    It 'Solo prepara servidor y herramientas con el puerto y servicio previstos' {
        $options=New-ControlPlusPostgreSqlOptions 'C:\Program Files\PostgreSQL\18' 'ClaveTemporal2026!'
        $options | Should Match 'enable-components=server,commandlinetools'
        $options | Should Match 'disable-components=pgAdmin,stackbuilder'
        $options | Should Match 'serverport=5432'
        $options | Should Match 'servicename=postgresql-x64-18'
        $options | Should Match 'install_runtimes=1'
        $options | Should Match 'mode=unattended'
    }
    It 'Rechaza otra dependencia antes de ejecutarla' { { Assert-ControlPlusPostgreSqlPayload 'C:\fake' ([pscustomobject]@{version='19';packagePath='evil.exe';sha256='0'}) } | Should Throw }
}

Describe 'Política de contraseñas de Edge' {
    BeforeEach {
        Mock New-Item {}
        Mock New-ItemProperty {}
        Mock Get-ItemProperty { [pscustomobject]@{PasswordManagerEnabled=0} }
    }
    It 'Escribe y verifica la política obligatoria sin guardar contraseñas' {
        Set-ControlPlusBrowserPolicy
        Assert-MockCalled New-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'PasswordManagerEnabled' -and $Value -eq 0 -and $PropertyType -eq 'DWord' }
    }
    It 'No confirma una política que quedó habilitada' {
        Mock Get-ItemProperty { [pscustomobject]@{PasswordManagerEnabled=1} }
        { Set-ControlPlusBrowserPolicy } | Should Throw
    }
}
