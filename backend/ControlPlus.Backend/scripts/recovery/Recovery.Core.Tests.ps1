#requires -Version 5.1
. (Join-Path $PSScriptRoot 'Recovery.Core.ps1')
Describe 'Lectura de configuracion para recuperar en Windows PowerShell' {
    It 'Lee servidor y base preservando los valores escapados del secreto' {
        $connection=Get-ControlPlusRecoveryConnection 'Host=127.0.0.1;Port=54321;Database=controlplus_test_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa;Username=controlplus_app;Password="valor;ficticio"'
        $connection['Host'] | Should Be '127.0.0.1'
        $connection['Port'] | Should Be '54321'
        $connection['Database'] | Should Be 'controlplus_test_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $connection['Username'] | Should Be 'controlplus_app'
        $connection['Password'] | Should Be 'valor;ficticio'
    }
    It 'Rechaza una conexion malformada' {
        { Get-ControlPlusRecoveryConnection 'Host="sin cierre' } | Should Throw
    }
}
