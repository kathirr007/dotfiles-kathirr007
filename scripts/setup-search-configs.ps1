<#
.SYNOPSIS
    Multi-Tool Search Provider Setup - launcher for Windows.
    Ensures Node.js is available, then runs the standalone cross-platform setup.

.DESCRIPTION
    Multiselect setup for the four search MCP servers (Exa, TinyFish, Tavily, Parallel)
    across OpenCode, Claude Code/Desktop, Cursor, Copilot CLI/VS Code, Codex, Kiro,
    Antigravity, Gemini CLI, Windsurf and Cline.
    Installs Node.js 16+ via winget/choco/scoop if it is missing, then delegates all
    configuration work to setup-search-configs.js.

    Run:  .\scripts\setup-search-configs.ps1 [options]
    Or:   irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.ps1 | iex
#>

param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Arguments
)

$ErrorActionPreference = 'Stop'
$RepoRaw = 'https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts'
$JsName = 'setup-search-configs.js'

function Write-Step { param([string]$Text) Write-Host "> $Text" -ForegroundColor Cyan }
function Write-Ok    { param([string]$Text) Write-Host "+ $Text" -ForegroundColor Green }
function Write-Warn  { param([string]$Text) Write-Host "! $Text" -ForegroundColor Yellow }
function Write-Err   { param([string]$Text) Write-Host "x $Text" -ForegroundColor Red }

function Refresh-Path {
    $machine = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machine;$user"
}

function Find-Node {
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Install-Node {
    Write-Step 'Node.js not found. Installing Node.js LTS...'
    $installed = $false
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        try {
            winget install --id OpenJS.NodeJS.LTS --accept-source-agreements --accept-package-agreements
            $installed = $true
        } catch { Write-Warn "winget install failed: $($_.Exception.Message)" }
    }
    if (-not $installed -and (Get-Command choco -ErrorAction SilentlyContinue)) {
        try { choco install nodejs-lts -y --no-progress; $installed = $true }
        catch { Write-Warn "choco install failed: $($_.Exception.Message)" }
    }
    if (-not $installed -and (Get-Command scoop -ErrorAction SilentlyContinue)) {
        try { scoop install nodejs-lts; $installed = $true }
        catch { Write-Warn "scoop install failed: $($_.Exception.Message)" }
    }
    Refresh-Path
    if (-not $installed) {
        Write-Err 'No supported package manager could install Node.js.'
        Write-Host 'Install Node.js 16+ from https://nodejs.org/ then re-run this script.'
        exit 1
    }
}

# Locate the JS file. When piped via `irm ... | iex` there is no PSScriptRoot.
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot $JsName))) {
    $Js = Join-Path $PSScriptRoot $JsName
} else {
    $Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('search-config-setup-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $Tmp -Force | Out-Null
    $Js = Join-Path $Tmp $JsName
    Write-Step "Downloading $JsName..."
    Invoke-WebRequest -Uri "$RepoRaw/$JsName" -OutFile $Js -UseBasicParsing
}

$Node = Find-Node
if (-not $Node) {
    Install-Node
    $Node = Find-Node
}
if (-not $Node) {
    Write-Err 'Node.js is still not available on PATH.'
    Write-Host 'Install Node.js 16+ from https://nodejs.org/ then re-run this script.'
    exit 1
}

Write-Ok "Using $Node ($(& $Node --version))"
& $Node $Js @Arguments
exit $LASTEXITCODE
