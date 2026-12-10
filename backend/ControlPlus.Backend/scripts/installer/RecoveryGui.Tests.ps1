#requires -Version 5.1
# Pruebas del estado de confirmacion con controles ficticios. No abren archivos privados, ventanas ni PostgreSQL.
$guiPath=Join-Path $PSScriptRoot 'Show-ControlPlusRecovery.ps1'
$tokens=$null; $parseErrors=$null
$guiAst=[Management.Automation.Language.Parser]::ParseFile($guiPath,[ref]$tokens,[ref]$parseErrors)
if ($parseErrors.Count) { throw 'La pantalla de recuperacion tiene errores de sintaxis.' }
$functionNames=@('Update-RecoveryButtons','Show-RecoveryPage','Get-RecoveryErrorMessage','Set-RecoverySummary')
foreach ($definition in $guiAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] },$false)) {
    if ($functionNames -contains $definition.Name) { . ([scriptblock]::Create($definition.Extent.Text)) }
}
Describe 'Confirmacion independiente de la recuperacion real' {
    BeforeEach {
        $script:ui=@{}
        foreach ($name in @('CancelPrepared','Next','Confirmation','Acknowledge','SummaryFile','SummaryBusiness','SummaryCounts','SummaryLatestSale','SummaryDestination','ReplacementWarning')) {
            $script:ui[$name]=[pscustomobject]@{IsEnabled=$true;Visibility='Visible';Content='';Text='';IsChecked=$false}
        }
        $script:ui.Confirmation | Add-Member -MemberType ScriptMethod -Name Clear -Value { $this.Text='' }
        $script:recoveryPage=2; $script:recoveryBusy=$false; $script:recoveryReady=$true; $script:recoveryReceiptId=('a'*32)
        $script:recoveryReplacesExisting=$false
        $script:prepared=[pscustomobject]@{ReceiptId=('b'*32);ReplacesExisting=$true;Summary=[pscustomobject]@{BackupFile='copia.dump.cpbk';EstablishmentName='Negocio ficticio';Products=10;Sales=25;LatestSale='2026-12-09T12:00:00Z'}}
    }
    It 'Mantiene recuperar deshabilitado cuando la copia solo esta preparada' {
        Update-RecoveryButtons
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.CancelPrepared.IsEnabled | Should Be $true
    }
    It 'Exige palabra exacta y aceptacion ademas del recibo preparado' {
        $script:ui.Confirmation.Text='RESTAURAR'
        Update-RecoveryButtons
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.Acknowledge.IsChecked=$true
        Update-RecoveryButtons
        $script:ui.Next.IsEnabled | Should Be $true
        $script:ui.Confirmation.Text='restaurar'
        Update-RecoveryButtons
        $script:ui.Next.IsEnabled | Should Be $false
    }
    It 'Nunca permite recuperar sin un recibo preparado aunque la confirmacion este escrita' {
        $script:recoveryReceiptId=''; $script:ui.Confirmation.Text='RESTAURAR'; $script:ui.Acknowledge.IsChecked=$true
        Update-RecoveryButtons
        $script:ui.Next.IsEnabled | Should Be $false
    }
    It 'Bloquea aplicar y descartar mientras una operacion esta ejecutandose' {
        $script:ui.Confirmation.Text='RESTAURAR'; $script:ui.Acknowledge.IsChecked=$true; $script:recoveryBusy=$true
        Update-RecoveryButtons
        $script:ui.Next.IsEnabled | Should Be $false
        $script:ui.CancelPrepared.IsEnabled | Should Be $false
    }
    It 'Carga un resumen existente y reinicia cualquier confirmacion anterior' {
        $script:ui.Confirmation.Text='RESTAURAR'; $script:ui.Acknowledge.IsChecked=$true
        Set-RecoverySummary $script:prepared
        $script:recoveryReceiptId | Should Be ('b'*32)
        $script:ui.Confirmation.Text | Should Be ''
        $script:ui.Acknowledge.IsChecked | Should Be $false
        $script:ui.SummaryBusiness.Text | Should Be 'Negocio ficticio'
        $script:ui.ReplacementWarning.Text | Should Match 'reemplazar'
    }
    It 'Distingue la recuperacion de otro equipo sin afirmar un reemplazo existente' {
        $script:prepared.ReplacesExisting=$false
        Set-RecoverySummary $script:prepared
        $script:ui.SummaryDestination.Text | Should Match 'equipo nuevo'
        $script:recoveryReplacesExisting | Should Be $false
    }
    It 'Rechaza resumen invalido antes de aceptar el recibo' {
        $script:recoveryReceiptId=''; $script:prepared.Summary.Sales=-1
        { Set-RecoverySummary $script:prepared } | Should Throw
        $script:recoveryReceiptId | Should Be ''
    }
    It 'Rechaza identificadores o destinos no validos' {
        $script:prepared.ReceiptId='..\fuera'
        { Set-RecoverySummary $script:prepared } | Should Throw
        $script:prepared.ReceiptId=('b'*32); $script:prepared.ReplacesExisting='true'
        { Set-RecoverySummary $script:prepared } | Should Throw
    }
    It 'No presenta mensajes arbitrarios de errores como instrucciones' {
        Get-RecoveryErrorMessage 'texto privado que no es codigo' | Should Match 'RECOVERY_OPERATION_FAILED'
        Get-RecoveryErrorMessage 'texto privado que no es codigo' | Should Not Match 'texto privado'
    }
}
