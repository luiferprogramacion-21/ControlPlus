#requires -Version 5.1
# Pruebas de solo lectura simuladas: no consultan servicios ni PostgreSQL reales.
. (Join-Path $PSScriptRoot 'Install-ControlPlus.Core.ps1')

Describe 'Contraseña actual de PostgreSQL' {
    It 'Conserva claves cortas y caracteres sin imponer la política de una clave nueva' {
        foreach ($password in @('x',' a! ',"á=ñ;\`"'",' ')) {
            { Assert-ControlPlusExistingPostgreSqlPassword $password } | Should Not Throw
        }
    }
    It 'Rechaza solo vacío o NUL' {
        { Assert-ControlPlusExistingPostgreSqlPassword '' } | Should Throw
        { Assert-ControlPlusExistingPostgreSqlPassword $null } | Should Throw
        { Assert-ControlPlusExistingPostgreSqlPassword ('a' + [char]0 + 'b') } | Should Throw
    }
}

Describe 'Protocolo de comprobación del trabajador sin conexión' {
    BeforeEach {
        $script:workerPath = Join-Path $PSScriptRoot 'Install-ControlPlus.Worker.ps1'
        $script:protocolSecret = 'SECRETO_FICTICIO_NO_PUBLICAR'
    }
    function Invoke-CheckWorker([string]$Json) {
        $hostPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $process = New-ControlPlusInstallerProcess $hostPath @('-NoProfile','-ExecutionPolicy','Bypass','-File',
            $script:workerPath,'-PackageDirectory',$TestDrive,'-Operation','check-postgres')
        try {
            [void]$process.Start()
            $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
            $bytes = [Text.Encoding]::UTF8.GetBytes($Json)
            try { $process.StandardInput.BaseStream.Write($bytes,0,$bytes.Length); $process.StandardInput.BaseStream.Flush() }
            finally { [Array]::Clear($bytes,0,$bytes.Length); $process.StandardInput.Close() }
            if (-not $process.WaitForExit(20000)) { $process.Kill(); throw 'El protocolo de prueba superó el tiempo permitido.' }
            $output = $stdout.GetAwaiter().GetResult(); $errorText = $stderr.GetAwaiter().GetResult()
            if ($output.Contains($script:protocolSecret) -or $errorText.Contains($script:protocolSecret)) { throw 'El protocolo publicó un dato privado ficticio.' }
            $process.ExitCode | Should Be 1
            return ($output | ConvertFrom-Json)
        }
        finally { $process.Dispose() }
    }
    It 'Solo acepta la contraseña para comprobar y no intenta instalar' {
        $result = Invoke-CheckWorker (@{ PostgresPassword=$script:protocolSecret; EstablishmentName='No debe aceptarse' } | ConvertTo-Json)
        $result.type | Should Be 'error'
        $result.code | Should Be 'POSTGRES_CHECK_REQUEST_INVALID'
    }
    It 'Distingue contraseña vacía antes de leer un paquete o abrir conexiones' {
        $result = Invoke-CheckWorker '{"PostgresPassword":""}'
        $result.code | Should Be 'POSTGRES_PASSWORD_REQUIRED'
    }
    It 'No devuelve JSON malformado ni secretos que contenga' {
        $result = Invoke-CheckWorker ('{"PostgresPassword":"' + $script:protocolSecret)
        $result.code | Should Be 'POSTGRES_CHECK_REQUEST_INVALID'
    }
    It 'Exige un paquete válido antes de consultar el servidor' {
        $result = Invoke-CheckWorker (@{ PostgresPassword=$script:protocolSecret } | ConvertTo-Json)
        $result.code | Should Be 'POSTGRES_PACKAGE_INVALID'
    }
}

Describe 'Comprobación previa sin base ni roles de ControlPlus' {
    BeforeEach {
        $script:probeData = Join-Path $TestDrive 'pgdata'
        $bin = Join-Path $TestDrive 'bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $bin 'psql.exe') -Value 'Ficticio: nunca se ejecuta.'
        $script:probeContext = @{ PgBinDirectory=$bin; PgPort=55481; PgDataDirectory=$script:probeData }
        $script:probeVersion = '180007'; $script:probeSuperuser = 'on'
        Mock Invoke-ControlPlusInstallerSql { return ($script:probeVersion + "`n" + $script:probeSuperuser + "`n" + $script:probeData) }
    }
    It 'Solo envía SHOW a postgres y conserva la contraseña exacta' {
        $result = Test-ControlPlusPostgreSqlConnection -Password ' a! ' -TestContext $script:probeContext
        $result.Code | Should Be 'POSTGRES_CONNECTION_OK'
        $result.ServerMajorVersion | Should Be 18
        Assert-MockCalled Invoke-ControlPlusInstallerSql -Times 1 -Exactly -Scope It -ParameterFilter {
            $Database -ceq 'postgres' -and $Password -ceq ' a! ' -and
            $Sql -ceq "SHOW server_version_num;`nSHOW is_superuser;`nSHOW data_directory;" -and
            $Context.PgPort -eq 55481
        }
    }
    It 'Rechaza servidor de otra versión' {
        $script:probeVersion = '170009'
        { Test-ControlPlusPostgreSqlConnection -Password 'x' -TestContext $script:probeContext } | Should Throw 'POSTGRES_VERSION_UNSUPPORTED'
    }
    It 'Rechaza falta de privilegios antes de crear objetos' {
        $script:probeSuperuser = 'off'
        { Test-ControlPlusPostgreSqlConnection -Password 'x' -TestContext $script:probeContext } | Should Throw 'POSTGRES_ADMIN_REQUIRED'
    }
    It 'No devuelve el contenido privado de un fallo de conexión' {
        Mock Invoke-ControlPlusInstallerSql { throw 'POSTGRES_CONNECTION_FAILED' }
        { Test-ControlPlusPostgreSqlConnection -Password 'x' -TestContext $script:probeContext } | Should Throw 'POSTGRES_CONNECTION_FAILED'
        $failure = Get-ControlPlusPostgreSqlCheckFailure 'POSTGRES_CONNECTION_FAILED'
        $failure.code | Should Be 'POSTGRES_CONNECTION_FAILED'
        (Get-ControlPlusPostgreSqlCheckFailure 'una excepción privada') | Should BeNullOrEmpty
    }
    It 'No permite apuntar el modo de prueba a los puertos del equipo operativo' {
        foreach ($port in @(5432,5000,0,65536)) {
            $script:probeContext.PgPort = $port
            { Test-ControlPlusPostgreSqlConnection -Password 'x' -TestContext $script:probeContext } | Should Throw 'POSTGRES_TEST_CONTEXT_INVALID'
        }
        Assert-MockCalled Invoke-ControlPlusInstallerSql -Times 0 -Exactly -Scope It
    }
    It 'Exige que PostgreSQL devuelva el directorio temporal del mismo escenario' {
        $script:probeData = Join-Path $TestDrive 'otro-cluster'
        { Test-ControlPlusPostgreSqlConnection -Password 'x' -TestContext $script:probeContext } | Should Throw 'POSTGRES_TEST_CONTEXT_INVALID'
    }
    It 'Rechaza directorios reales y no intenta conectar' {
        $script:probeContext.PgDataDirectory = 'C:\Program Files\PostgreSQL\18\data'
        { Test-ControlPlusPostgreSqlConnection -Password 'x' -TestContext $script:probeContext } | Should Throw 'POSTGRES_TEST_CONTEXT_INVALID'
        Assert-MockCalled Invoke-ControlPlusInstallerSql -Times 0 -Exactly -Scope It
    }
}
