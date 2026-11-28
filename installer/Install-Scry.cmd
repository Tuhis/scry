@echo off
rem Double-click to install or update the Scry addon for WoW: Forever.
rem Runs the newest Install-Scry.ps1 from GitHub; extra arguments are passed on,
rem e.g. Install-Scry.cmd -Uninstall
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Invoke-RestMethod -UseBasicParsing 'https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1'))) %*"
echo.
pause
