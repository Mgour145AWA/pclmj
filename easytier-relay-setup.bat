@echo off
setlocal EnableExtensions
set "SCRIPT=%~dp0easytier-relay-setup.ps1"

:: Check for administrator rights
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo This script needs Administrator rights to open the firewall and install the auto-start task.
    echo Requesting elevation...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    goto :eof
)

:: Run the PowerShell relay setup (bypass execution policy for this run only)
echo Running EasyTier relay setup...
powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"

echo.
echo ============================================================
echo If you saw errors above, run this .bat again as Administrator.
echo ============================================================
pause
