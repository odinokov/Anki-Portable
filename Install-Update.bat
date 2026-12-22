@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0App\Utils\Update-Anki.ps1"
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
