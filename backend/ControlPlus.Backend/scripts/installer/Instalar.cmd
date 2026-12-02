@echo off
setlocal
cd /d "%~dp0"
set "CONTROLPLUS_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "CONTROLPLUS_PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%CONTROLPLUS_PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0Show-ControlPlusInstaller.ps1"
endlocal
