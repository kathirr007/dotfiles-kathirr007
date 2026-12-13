@echo off
REM OpenCode K: Drive Setup - Batch wrapper for PowerShell script
REM Run this from the K: drive Windows installation

echo === OpenCode K: Drive Setup ===
echo Dotfiles repo: J:\Development\dotfiles-kathirr007
echo Target: K:\Users\Admin
echo.

REM Check if running on K: drive
for /f "tokens=1 delims==" %%a in ('wmic logicaldisk get caption^, volumename 2^>nul ^| find "K:"') do set ON_K_DRIVE=1
if not defined ON_K_DRIVE (
    echo WARNING: This script should be run from the K: drive
    echo Continue anyway? (y/N)
    set /p CONFIRM=
    if /i not "%CONFIRM%"=="y" exit /b 1
)

REM Install chezmoi if not present
where chezmoi >nul 2>&1
if %errorlevel% neq 0 (
    echo Installing chezmoi...
    winget install --id twpayne.chezmoi --accept-source-agreements --accept-package-agreements
    REM Refresh PATH - requires new shell, so we'll just continue
)

REM Apply configuration
echo Applying OpenCode configuration...
chezmoi init --source "J:\Development\dotfiles-kathirr007" --destination "K:\Users\Admin" --apply=false
chezmoi apply --source "J:\Development\dotfiles-kathirr007" --destination "K:\Users\Admin" -v

echo.
echo === Setup Complete ===
echo Next steps:
echo 1. Restart OpenCode if running
echo 2. Run 'opencode mcp list' to verify MCP servers
echo 3. For Tavily MCP: run '/mcps' in OpenCode and sign in
echo 4. For TinyFish MCP: run 'opencode mcp auth tinyfish' if needed
pause