<#
.SYNOPSIS
    Add the TinyFish, Tavily, Exa and Firecrawl search MCP servers to OpenCode.

.DESCRIPTION
    Windows twin of setup-opencode-search-mcp.sh. Merges only
    mcp.servers.<id> for the selected providers into your OpenCode config,
    preserving everything else, with a timestamped backup first.

    Run it:
        .\scripts\setup-opencode-search-mcp.ps1
        irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.ps1 | iex

    With flags (download first, iex cannot take arguments easily):
        Invoke-WebRequest https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.ps1 -OutFile .\setup-opencode-search-mcp.ps1
        .\setup-opencode-search-mcp.ps1 -Only exa,tavily -Yes
        .\setup-opencode-search-mcp.ps1 -Auth exa=env, tavily=oauth, firecrawl=skip

    Per provider you choose: OAuth/no-key, paste an API key now (stored in
    <config-dir>\secrets\<id>-api-key and referenced as {file:secrets/...}),
    an environment variable ({env:...} - key stays in your env), keep the
    existing entry, or skip. Secrets are never written into the config itself.

.PARAMETER Only
    Providers to configure: tinyfish,tavily,exa,firecrawl (default: all).

.PARAMETER Auth
    Auth mode per provider, e.g. -Auth exa=env, tavily=oauth, firecrawl=skip.
    Modes: oauth | env | env:VAR | skip. Paste/keep are interactive-only.

.PARAMETER Yes
    Non-interactive: every selected provider gets OAuth/no-key.

.PARAMETER Config
    OpenCode config file (default: auto-detect opencode.jsonc/opencode.json
    in $env:OPENCODE_CONFIG_DIR or ~/.config/opencode; a jsonc holding only
    "$schema" next to a real opencode.json means the .json is used).

.PARAMETER DryRun
    Show what would be written; change nothing.

.PARAMETER Help
    Show this help.

.NOTES
    Comments in a .jsonc are lost when rewritten (a backup keeps the original).
    Afterwards restart OpenCode and check `opencode mcp list`; authenticate
    OAuth servers with /mcp inside OpenCode if they do not connect.
    Linux/macOS/Termux: scripts/setup-opencode-search-mcp.sh
#>
param(
    [string]$Only,
    [string[]]$Auth,
    [switch]$Yes,
    [string]$Config,
    [switch]$DryRun,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

if ($Help) { Get-Help $PSCommandPath -Full -ErrorAction SilentlyContinue | Out-String | Write-Host; return }

$AllProviders = @('tinyfish', 'tavily', 'exa', 'firecrawl')
$Providers = @{
    tinyfish  = @{ Name = 'TinyFish';  Url = 'https://agent.tinyfish.ai/mcp';       Header = 'X-API-Key';     Prefix = '';       Env = 'TINYFISH_API_KEY' }
    tavily    = @{ Name = 'Tavily';    Url = 'https://mcp.tavily.com/mcp/';         Header = 'Authorization'; Prefix = 'Bearer '; Env = 'TAVILY_API_KEY' }
    exa       = @{ Name = 'Exa';       Url = 'https://mcp.exa.ai/mcp';              Header = 'x-api-key';     Prefix = '';       Env = 'EXA_API_KEY' }
    firecrawl = @{ Name = 'Firecrawl'; Url = 'https://mcp.firecrawl.dev/v2/mcp';    Header = 'Authorization'; Prefix = 'Bearer '; Env = 'FIRECRAWL_API_KEY' }
}
# oauth field in key modes / oauth mode ('' = omit). Matches known-good entries:
# exa/firecrawl set oauth:false when a key is used; exa sets oauth:true keyless.
$OAuthOnKey   = @{ exa = $false; firecrawl = $false }
$OAuthOnOAuth = @{ exa = $true }

function Write-Step { param([string]$Text) Write-Host "> $Text" -ForegroundColor Cyan }
function Write-Ok    { param([string]$Text) Write-Host "+ $Text" -ForegroundColor Green }
function Write-Warn2 { param([string]$Text) Write-Host "! $Text" -ForegroundColor Yellow }

function Die { param([string]$Text) throw $Text }

# --- args -----------------------------------------------------------------------
$Selected = @()
if ($Only) {
    foreach ($raw in ($Only -split ',')) {
        $id = $raw.Trim().ToLower()
        if (-not $id) { continue }
        if ($id -notin $AllProviders) { Die "Unknown provider '$id'. Valid: $($AllProviders -join ', ')" }
        $Selected += $id
    }
} else { $Selected = $AllProviders }
if (-not $Selected) { Die 'No providers selected (-Only).' }

$AuthMap = @{}
if ($Auth) {
    foreach ($spec in ($Auth -join ',' -split ',')) {
        $spec = $spec.Trim(); if (-not $spec) { continue }
        if ($spec -notmatch '^([a-z]+)=(.+)$') { Die "Invalid -Auth spec '$spec' (expected provider=mode)" }
        $pid2 = $Matches[1].ToLower(); $pmode = $Matches[2].Trim().ToLower()
        if ($pid2 -notin $AllProviders) { Die "Unknown provider in -Auth: $pid2" }
        if ($pmode -in @('paste', 'keep')) { Die "-Auth $pid2=$pmode is interactive-only; omit it or pick oauth|env|skip" }
        if ($pmode -notin @('oauth', 'env', 'skip') -and -not $pmode.StartsWith('env:')) { Die "Invalid -Auth mode '$pmode' for $pid2 (oauth|env[:VAR]|skip)" }
        $AuthMap[$pid2] = $pmode
    }
}

# --- config resolution ------------------------------------------------------------
$ConfigDir = if ($env:OPENCODE_CONFIG_DIR) { $env:OPENCODE_CONFIG_DIR } else { Join-Path $HOME '.config\opencode' }

function Strip-JsonComments([string]$Text) {
    $sb = [System.Text.StringBuilder]::new()
    $inStr = $false; $esc = $false; $i = 0
    while ($i -lt $Text.Length) {
        $c = $Text[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            $i += 1; continue
        }
        if ($c -eq '"') { $inStr = $true; [void]$sb.Append($c); $i += 1; continue }
        if ($c -eq '/' -and $i + 1 -lt $Text.Length -and $Text[$i + 1] -eq '/') {
            while ($i -lt $Text.Length -and $Text[$i] -notin "`r", "`n") { $i += 1 }
            continue
        }
        if ($c -eq '/' -and $i + 1 -lt $Text.Length -and $Text[$i + 1] -eq '*') {
            $i += 2
            while ($i + 1 -lt $Text.Length -and -not ($Text[$i] -eq '*' -and $Text[$i + 1] -eq '/')) { $i += 1 }
            $i += 2; continue
        }
        [void]$sb.Append($c); $i += 1
    }
    return $sb.ToString()
}

function Load-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $text = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($text)) { return [pscustomobject]@{} }
    try {
        $stripped = Strip-JsonComments $text
        $clean = $stripped -replace ',\s*([}\]])', '$1'
        return ($clean | ConvertFrom-Json)
    }
    catch { return 'UNPARSEABLE' }
}

function Resolve-ConfigFile {
    if ($Config) { return [System.IO.Path]::GetFullPath($Config) }
    $jsonc = Join-Path $ConfigDir 'opencode.jsonc'
    $json  = Join-Path $ConfigDir 'opencode.json'
    if (Test-Path -LiteralPath $jsonc) {
        $data = Load-JsonFile $jsonc
        $real = $false
        if ($data -is [pscustomobject]) {
            $real = @(($data.PSObject.Properties.Name | Where-Object { $_ -ne '$schema' })).Count -gt 0
        }
        if ($real -or -not (Test-Path -LiteralPath $json)) { return $jsonc }
        return $json
    }
    if (Test-Path -LiteralPath $json) { return $json }
    return $jsonc
}

Write-Step "Resolving OpenCode config in $ConfigDir ..."
$ConfigFile = Resolve-ConfigFile
$Existing = Load-JsonFile $ConfigFile
if ($Existing -eq 'UNPARSEABLE') {
    Die "Config $ConfigFile exists but is not parseable JSON/JSONC. Fix or move it, pass -Config <path>, and re-run."
}
if ($null -eq $Existing) { $Existing = [pscustomobject]@{} }
$CfgDir = Split-Path -Parent $ConfigFile
Write-Ok "Config: $ConfigFile"

function Get-Servers($Data) {
    if ($Data -isnot [pscustomobject] -or -not $Data.PSObject.Properties['mcp']) { return $null }
    if ($Data.mcp -isnot [pscustomobject] -or -not $Data.mcp.PSObject.Properties['servers']) { return $null }
    return $Data.mcp.servers
}
function Existing-Ref([string]$Id) {
    $servers = Get-Servers $Existing
    if (-not $servers -or -not $servers.PSObject.Properties[$Id]) { return $null }
    $entry = $servers.$Id
    if ($entry.PSObject.Properties['headers'] -and $entry.headers) {
        return (($entry.headers.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join '; ')
    }
    return '(entry present, no header)'
}
function Has-Existing([string]$Id) {
    $servers = Get-Servers $Existing
    return [bool]($servers -and $servers.PSObject.Properties[$Id])
}

function Read-Secret([string]$PromptText) {
    $secure = Read-Host -AsSecureString $PromptText
    if (-not $secure) { return '' }
    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# --- per-provider auth choices ------------------------------------------------------
$Entries = [ordered]@{}
foreach ($pid3 in $Selected) {
    $p = $Providers[$pid3]
    $secret = "$pid3-api-key"
    $mode = ''; $envValue = ''

    if ($AuthMap.ContainsKey($pid3)) {
        $spec = $AuthMap[$pid3]
        if ($spec -eq 'oauth') { $mode = 'oauth' }
        elseif ($spec -eq 'skip') { $mode = 'skip' }
        elseif ($spec -eq 'env') { $mode = 'env'; $envValue = $p.Env }
        elseif ($spec.StartsWith('env:')) { $mode = 'env'; $envValue = $spec.Substring(4) }
    } elseif ($Yes) {
        $mode = 'oauth'
    } else {
        Write-Host ""
        Write-Host "== $($p.Name)  ($($p.Url))"
        $cur = Existing-Ref $pid3
        if ($cur) { Write-Host "   current: $cur" }
        Write-Host "   1) OAuth / no key"
        Write-Host "   2) Paste API key now (stored in $CfgDir\secrets\$secret)"
        Write-Host "   3) Environment variable {env:$($p.Env)}"
        if ($cur) { Write-Host "   4) Keep existing entry" }
        Write-Host "   0) Skip this provider"
        $def = if ($cur) { '4' } else { '1' }
        $choice = (Read-Host "   Choose [default $def]").Trim()
        if (-not $choice) { $choice = $def }
        switch ($choice) {
            '1' { $mode = 'oauth' }
            '2' { $mode = 'paste' }
            '3' { $mode = 'env'; $envValue = $p.Env }
            '4' { $mode = 'keep' }
            '0' { $mode = 'skip' }
            default { Write-Warn2 "Invalid choice '$choice' - skipping $($p.Name)."; $mode = 'skip' }
        }
    }

    if ($mode -eq 'keep' -and -not (Has-Existing $pid3)) {
        Write-Warn2 "$($p.Name) has no existing entry to keep - using OAuth/no-key."
        $mode = 'oauth'
    }

    switch ($mode) {
        'skip' { Write-Host "- $($p.Name) ($pid3): skipped" }
        'keep' { Write-Host "- $($p.Name) ($pid3): keeping existing entry" }
        'oauth' {
            $entry = [pscustomobject]@{ type = 'remote'; url = $p.Url }
            if ($OAuthOnOAuth.ContainsKey($pid3)) { $entry | Add-Member -NotePropertyName oauth -NotePropertyValue $OAuthOnOAuth[$pid3] }
            $Entries[$pid3] = $entry
            Write-Ok "$($p.Name) ($pid3): OAuth/no-key entry ($($p.Url))"
        }
        'env' {
            if (-not $envValue) { $envValue = $p.Env }
            if (-not [Environment]::GetEnvironmentVariable($envValue)) {
                Write-Warn2 "$envValue is not set - set it before starting OpenCode, e.g.: `$env:$envValue = '<your-key>' (or [Environment]::SetEnvironmentVariable(...,'User'))"
            }
            $entry = [pscustomobject]@{ type = 'remote'; url = $p.Url }
            if ($OAuthOnKey.ContainsKey($pid3)) { $entry | Add-Member -NotePropertyName oauth -NotePropertyValue $OAuthOnKey[$pid3] }
            $entry | Add-Member -NotePropertyName headers -NotePropertyValue ([pscustomobject]@{ $($p.Header) = "$($p.Prefix){env:$envValue}" })
            $Entries[$pid3] = $entry
            Write-Ok "$($p.Name) ($pid3): {env:$envValue} header"
        }
        'paste' {
            $key = Read-Secret "   Paste the $($p.Name) API key (hidden, Enter to skip)"
            if ([string]::IsNullOrWhiteSpace($key)) {
                Write-Warn2 "No key entered - using OAuth/no-key for $($p.Name)."
                $entry = [pscustomobject]@{ type = 'remote'; url = $p.Url }
                if ($OAuthOnOAuth.ContainsKey($pid3)) { $entry | Add-Member -NotePropertyName oauth -NotePropertyValue $OAuthOnOAuth[$pid3] }
                $Entries[$pid3] = $entry
                Write-Ok "$($p.Name) ($pid3): OAuth/no-key entry ($($p.Url))"
            } else {
                $secretDir = Join-Path $CfgDir 'secrets'
                New-Item -ItemType Directory -Path $secretDir -Force | Out-Null
                $secretPath = Join-Path $secretDir $secret
                [System.IO.File]::WriteAllText($secretPath, $key.Trim(), (New-Object System.Text.UTF8Encoding $false))
                $key = $null
                $entry = [pscustomobject]@{ type = 'remote'; url = $p.Url }
                if ($OAuthOnKey.ContainsKey($pid3)) { $entry | Add-Member -NotePropertyName oauth -NotePropertyValue $OAuthOnKey[$pid3] }
                $entry | Add-Member -NotePropertyName headers -NotePropertyValue ([pscustomobject]@{ $($p.Header) = "$($p.Prefix){file:secrets/$secret}" })
                $Entries[$pid3] = $entry
                Write-Ok "$($p.Name) ($pid3): key stored in $secretPath (config references it via {file:...})"
            }
        }
    }
}

if ($Entries.Count -eq 0) { Write-Host 'Nothing to do (all selected providers skipped/kept).'; return }

# --- merge ----------------------------------------------------------------------
if ($DryRun) {
    Write-Step "Dry run - would merge into $ConfigFile :"
    ([pscustomobject]@{ mcp = [pscustomobject]@{ servers = $Entries } } | ConvertTo-Json -Depth 10) | Write-Host
    Write-Host 'Dry run - nothing was written.'
    return
}

Write-Step "Writing mcp.servers to $ConfigFile ..."
$data = $Existing
if (-not $data.PSObject.Properties['$schema']) {
    $data | Add-Member -NotePropertyName '$schema' -NotePropertyValue 'https://opencode.ai/config.json'
}
if (-not $data.PSObject.Properties['mcp'] -or $data.mcp -isnot [pscustomobject]) {
    if ($data.PSObject.Properties['mcp']) { $data.mcp = [pscustomobject]@{} }
    else { $data | Add-Member -NotePropertyName mcp -NotePropertyValue ([pscustomobject]@{}) }
}
if (-not $data.mcp.PSObject.Properties['servers'] -or $data.mcp.servers -isnot [pscustomobject]) {
    if ($data.mcp.PSObject.Properties['servers']) { $data.mcp.servers = [pscustomobject]@{} }
    else { $data.mcp | Add-Member -NotePropertyName servers -NotePropertyValue ([pscustomobject]@{}) }
}
$servers = $data.mcp.servers
foreach ($id in $Entries.Keys) {
    if ($servers.PSObject.Properties[$id]) { $servers.$id = $Entries[$id] }
    else { $servers | Add-Member -NotePropertyName $id -NotePropertyValue $Entries[$id] }
}

New-Item -ItemType Directory -Path $CfgDir -Force | Out-Null
if (Test-Path -LiteralPath $ConfigFile) {
    $backup = "$ConfigFile.bak.$(Get-Date -Format 'yyyyMMddHHmmss')"
    Copy-Item -LiteralPath $ConfigFile -Destination $backup
    Write-Ok "Backup: $backup"
}
$jsonText = $data | ConvertTo-Json -Depth 100
[System.IO.File]::WriteAllText($ConfigFile, $jsonText + "`n", (New-Object System.Text.UTF8Encoding $false))

$check = Get-Servers (Load-JsonFile $ConfigFile)
foreach ($id in $Entries.Keys) {
    if (-not $check -or -not $check.PSObject.Properties[$id]) { Die "Verification failed: '$id' missing from $ConfigFile after write." }
}
Write-Ok "Verified: $ConfigFile now contains the selected server(s)."

$opencode = Get-Command opencode -ErrorAction SilentlyContinue
if ($opencode) {
    try { & opencode api post /api/location/reload *> $null } catch { }
}

Write-Host @"

Next steps:
  1. (Re)start OpenCode, then check:  opencode mcp list
  2. OAuth providers: if a server does not connect, authenticate it from
     inside OpenCode with /mcp (or: opencode mcp auth <name>).
  3. Env-var providers: set TINYFISH_API_KEY / TAVILY_API_KEY / EXA_API_KEY /
     FIRECRAWL_API_KEY in the environment that launches OpenCode.
  4. Pasted keys live in $CfgDir\secrets\ - keep them private; never commit them.
"@
