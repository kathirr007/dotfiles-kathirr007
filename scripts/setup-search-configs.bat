@echo off
REM Multi-Tool Search Provider Setup - double-click launcher for Windows
REM Ensures Node.js is available (via the PowerShell launcher), then runs the setup.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-search-configs.ps1" %*
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo Setup exited with an error. See the output above.
    pause
)
