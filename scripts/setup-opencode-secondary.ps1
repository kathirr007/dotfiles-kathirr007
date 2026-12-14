<#
.SYNOPSIS
    Sets up OpenCode configuration on a secondary Windows drive/machine using chezmoi-managed dotfiles.

.DESCRIPTION
    This script applies the chezmoi-managed OpenCode configuration to a target user profile.
    It installs chezmoi and age if needed, configures the source directory, and applies the configuration.

.NOTES
    Run this script from the target machine/drive.
    Requires: Administrator privileges for chezmoi/age install, internet access for downloading.
    The private age key (identity.age) must be available in your password manager or copied from primary machine.

.PARAMETER DotfilesRepo
    Path to the dotfiles repository (default: $env:CHEZMOI_SOURCE_DIR or $env:LOCALAPPDATA\chezmoi, or a common Development path)

.PARAMETER TargetUser
    Target username (default: current user)

.PARAMETER TargetDrive
    Target drive letter (default: current drive)

.PARAMETER RepoRoot
    Explicit repo root path (overrides DotfilesRepo)
#>

param(
    [string]$DotfilesRepo = "",
    [string]$TargetUser = $env:USERNAME,
    [string]$TargetDrive = (Get-Location).Drive.Name,
    [string]$RepoRoot = ""
)

Write-Host "=== OpenCode Secondary Machine Setup ===" -ForegroundColor Cyan

# Determine repo root
if ($RepoRoot) {
    $repoRoot = $RepoRoot
} elseif ($DotfilesRepo) {
    $repoRoot = $DotfilesRepo
} else {
    # Try to find repo in common locations
    $commonPaths = @()
    if ($env:CHEZMOI_SOURCE_DIR) { $commonPaths += $env:CHEZMOI_SOURCE_DIR }
    $commonPaths += @(
        "$env:LOCALAPPDATA\chezmoi",
        "$env:USERPROFILE\Development\dotfiles-kathirr007",
        "$env:USERPROFILE\dotfiles-kathirr007",
        "$env:USERPROFILE\Development\dotfiles",
        "$env:USERPROFILE\dotfiles",
        "J:\Development\dotfiles-kathirr007",
        "D:\Development\dotfiles-kathirr007"
    )
    $repoRoot = $commonPaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $repoRoot) {
        Write-Error "Could not locate dotfiles repo. Please specify -RepoRoot parameter."
        exit 1
    }
}

$targetDir = "${TargetDrive}:\Users\$TargetUser"
Write-Host "Dotfiles repo: $repoRoot" -ForegroundColor Gray
Write-Host "Target: $targetDir" -ForegroundColor Gray

# Check if running on target drive
$currentDrive = (Get-Location).Drive.Name
if ($currentDrive -ne $TargetDrive) {
    Write-Warning "This script should be run from the ${TargetDrive} drive (currently on ${currentDrive}:)"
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

# Install age if not present
if (-not (Get-Command age -ErrorAction SilentlyContinue)) {
    Write-Host "Installing age..." -ForegroundColor Yellow
    winget install --id FiloSottile.age --accept-source-agreements --accept-package-agreements
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
}

# Verify chezmoi and age
$chezmoiVersion = chezmoi --version 2>&1
Write-Host "chezmoi: $chezmoiVersion" -ForegroundColor Green
$ageVersion = age --version 2>&1
Write-Host "age: $ageVersion" -ForegroundColor Green

# Check for private age key
$identityAgePath = "$env:USERPROFILE\.config\age\identity.age"
if (-not (Test-Path $identityAgePath)) {
    Write-Warning "Private age key not found at $identityAgePath"
    Write-Host "Please copy identity.age from your primary machine or password manager to $identityAgePath" -ForegroundColor Yellow
    Write-Host "Press Enter after copying, or Ctrl+C to cancel..." -ForegroundColor Yellow
    Read-Host | Out-Null
    if (-not (Test-Path $identityAgePath)) {
        Write-Error "identity.age still not found. Exiting."
        exit 1
    }
}

# Set up chezmoi with the dotfiles repo as source
Write-Host "Initializing chezmoi with dotfiles repo..." -ForegroundColor Yellow
chezmoi init --source "$repoRoot" --destination "$targetDir" --apply=false

# Apply the configuration
Write-Host "Applying OpenCode configuration..." -ForegroundColor Yellow
chezmoi apply --source "$repoRoot" --destination "$targetDir" -v

# Verify the applied files
Write-Host "`nVerifying applied configuration..." -ForegroundColor Cyan
$opencodeJson = "$targetDir\.config\opencode\opencode.json"
$agentsMd = "$targetDir\.config\opencode\AGENTS.md"
$secretsDir = "$targetDir\.config\opencode\secrets"

$allGood = $true
if (Test-Path $opencodeJson) {
    Write-Host "✓ opencode.json applied" -ForegroundColor Green
    $content = Get-Content $opencodeJson -Raw
    if ($content -match 'tinyfish-api-key') { Write-Host "  ✓ TinyFish API key reference present" -ForegroundColor Green }
    if ($content -match 'exa-api-key') { Write-Host "  ✓ Exa API key reference present" -ForegroundColor Green }
} else {
    Write-Host "✗ opencode.json NOT found" -ForegroundColor Red
    $allGood = $false
}

if (Test-Path $agentsMd) {
    Write-Host "✓ AGENTS.md applied" -ForegroundColor Green
} else {
    Write-Host "✗ AGENTS.md NOT found" -ForegroundColor Red
    $allGood = $false
}

if (Test-Path $secretsDir) {
    Write-Host "✓ secrets directory present" -ForegroundColor Green
    $exaKey = "$secretsDir\exa-api-key"
    $tfKey = "$secretsDir\tinyfish-api-key"
    if (Test-Path $exaKey) { Write-Host "  ✓ Exa API key file present" -ForegroundColor Green }
    if (Test-Path $tfKey) { Write-Host "  ✓ TinyFish API key file present" -ForegroundColor Green }
} else {
    Write-Host "✗ secrets directory NOT found" -ForegroundColor Red
    $allGood = $false
}

# Check skills
$skillsDir = "$targetDir\.agents\skills"
if (Test-Path $skillsDir) {
    $skillCount = (Get-ChildItem $skillsDir -Directory).Count
    Write-Host "✓ Skills directory present ($skillCount skills)" -ForegroundColor Green
} else {
    Write-Host "✗ Skills directory NOT found" -ForegroundColor Red
    $allGood = $false
}

Write-Host "`n=== Setup Complete ===" -ForegroundColor Cyan
if ($allGood) {
    Write-Host "✓ All components verified successfully!" -ForegroundColor Green
} else {
    Write-Host "⚠ Some components missing - check output above" -ForegroundColor Yellow
}

Write-Host "`nNext steps:" -ForegroundColor Yellow
Write-Host "1. Restart OpenCode if running" -ForegroundColor Gray
Write-Host "2. Run 'opencode mcp list' to verify MCP servers" -ForegroundColor Gray
Write-Host "3. For Tavily MCP: run '/mcps' in OpenCode and sign in" -ForegroundColor Gray
Write-Host "4. For TinyFish MCP: run 'opencode mcp auth tinyfish' if needed" -ForegroundColor Gray