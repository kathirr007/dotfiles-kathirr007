<#
.SYNOPSIS
    Sets up OpenCode configuration on the K: drive Windows installation using chezmoi-managed dotfiles.

.DESCRIPTION
    This script applies the chezmoi-managed OpenCode configuration to the K:\Users\Admin profile.
    It installs chezmoi if needed, configures the source directory, and applies the configuration.

.NOTES
    Run this script from the K: drive Windows installation (booted into that OS).
    Requires: Administrator privileges for chezmoi install, internet access for downloading chezmoi.
#>

param(
    [string]$DotfilesRepo = "J:\Development\dotfiles-kathirr007",
    [string]$TargetUser = "Admin",
    [string]$TargetDrive = "K:"
)

Write-Host "=== OpenCode K: Drive Setup ===" -ForegroundColor Cyan
Write-Host "Dotfiles repo: $DotfilesRepo" -ForegroundColor Gray
Write-Host "Target: $TargetDrive\Users\$TargetUser" -ForegroundColor Gray

# Check if running on K: drive
$currentDrive = (Get-Location).Drive.Name
if ($currentDrive -ne $TargetDrive.TrimEnd(':')) {
    Write-Warning "This script should be run from the $TargetDrive drive (currently on $currentDrive:)"
    Write-Host "Continue anyway? (y/N)" -NoNewline
    $confirm = Read-Host
    if ($confirm -notmatch '^y') { exit 1 }
}

# Install chezmoi if not present
if (-not (Get-Command chezmoi -ErrorAction SilentlyContinue)) {
    Write-Host "Installing chezmoi..." -ForegroundColor Yellow
    winget install --id twpayne.chezmoi --accept-source-agreements --accept-package-agreements
    # Refresh PATH
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
}

# Verify chezmoi
$chezmoiVersion = chezmoi --version 2>&1
Write-Host "chezmoi: $chezmoiVersion" -ForegroundColor Green

# Set up chezmoi with the dotfiles repo as source
Write-Host "Initializing chezmoi with dotfiles repo..." -ForegroundColor Yellow
$targetDir = "$TargetDrive\Users\$TargetUser"
chezmoi init --source "$DotfilesRepo" --destination "$targetDir" --apply=false

# Apply the configuration
Write-Host "Applying OpenCode configuration..." -ForegroundColor Yellow
chezmoi apply --source "$DotfilesRepo" --destination "$targetDir" -v

# Verify the applied files
Write-Host "`nVerifying applied configuration..." -ForegroundColor Cyan
$opencodeJson = "$targetDir\.config\opencode\opencode.json"
$agentsMd = "$targetDir\.config\opencode\AGENTS.md"
$secretsDir = "$targetDir\.config\opencode\secrets"

if (Test-Path $opencodeJson) {
    Write-Host "✓ opencode.json applied" -ForegroundColor Green
    $content = Get-Content $opencodeJson -Raw
    if ($content -match 'tinyfish-api-key') { Write-Host "  ✓ TinyFish API key reference present" -ForegroundColor Green }
    if ($content -match 'exa-api-key') { Write-Host "  ✓ Exa API key reference present" -ForegroundColor Green }
} else {
    Write-Host "✗ opencode.json NOT found" -ForegroundColor Red
}

if (Test-Path $agentsMd) {
    Write-Host "✓ AGENTS.md applied" -ForegroundColor Green
} else {
    Write-Host "✗ AGENTS.md NOT found" -ForegroundColor Red
}

if (Test-Path $secretsDir) {
    Write-Host "✓ secrets directory present" -ForegroundColor Green
    $exaKey = "$secretsDir\exa-api-key"
    $tfKey = "$secretsDir\tinyfish-api-key"
    if (Test-Path $exaKey) { Write-Host "  ✓ Exa API key file present" -ForegroundColor Green }
    if (Test-Path $tfKey) { Write-Host "  ✓ TinyFish API key file present" -ForegroundColor Green }
} else {
    Write-Host "✗ secrets directory NOT found" -ForegroundColor Red
}

# Check skills
$skillsDir = "$targetDir\.agents\skills"
if (Test-Path $skillsDir) {
    $skillCount = (Get-ChildItem $skillsDir -Directory).Count
    Write-Host "✓ Skills directory present ($skillCount skills)" -ForegroundColor Green
} else {
    Write-Host "✗ Skills directory NOT found" -ForegroundColor Red
}

Write-Host "`n=== Setup Complete ===" -ForegroundColor Cyan
Write-Host "Next steps on K: drive:" -ForegroundColor Yellow
Write-Host "1. Restart OpenCode if running" -ForegroundColor Gray
Write-Host "2. Run 'opencode mcp list' to verify MCP servers" -ForegroundColor Gray
Write-Host "3. For Tavily MCP: run '/mcps' in OpenCode and sign in" -ForegroundColor Gray
Write-Host "4. For TinyFish MCP: run 'opencode mcp auth tinyfish' if needed" -ForegroundColor Gray