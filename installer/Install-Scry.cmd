@echo off
rem Double-click to install or update the Scry addon for WoW: Forever.
rem Downloads the newest Install-Scry.ps1 from GitHub and runs it with -File, so
rem extra arguments bind as real parameters, e.g.
rem   Install-Scry.cmd -WowDir "D:\Games\World of Warcraft"
rem   Install-Scry.cmd -Uninstall
setlocal
set "SCRY_PS1=%TEMP%\Install-Scry-%RANDOM%%RANDOM%.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference = 'SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1' -OutFile $env:SCRY_PS1"
if errorlevel 1 (
    echo Could not download the installer from GitHub.
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRY_PS1%" %*
)
if exist "%SCRY_PS1%" del "%SCRY_PS1%"
echo.
pause
