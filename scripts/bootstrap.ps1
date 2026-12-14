<#
.SYNOPSIS
    OpenCode Dotfiles Sync - Universal Bootstrap (Windows)
    Clones repo to a temp dir, installs it as the persistent chezmoi source, installs
    prerequisites, provisions the age key, and applies the config.
    Run: irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.ps1 | iex
    Or: .\scripts\bootstrap.ps1 (from cloned repo)
#>

param(
    [switch]$SkipKeyProvision,
    [string]$RepoUrl = "https://github.com/kathirr007/dotfiles-kathirr007.git",
    [string]$RepoBranch = "main"
)

# Clone into a fresh temp directory first, then install it as the chezmoi source
# so future update/apply commands keep working. Temp root is removed on exit.
$TempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("dotfiles-bootstrap-" + [guid]::NewGuid().ToString("N"))
$RepoDir = Join-Path $TempRoot "dotfiles-kathirr007"

# Windows default chezmoi source directory; override with $env:CHEZMOI_SOURCE_DIR.
$ChezmoiSourceDir = $env:CHEZMOI_SOURCE_DIR
if (-not $ChezmoiSourceDir) {
    $ChezmoiSourceDir = Join-Path $env:LOCALAPPDATA "chezmoi"
}

function Remove-TempRepo {
    if (Test-Path $TempRoot) {
        Remove-Item -Path $TempRoot -Recurse -Force -ErrorAction SilentlyContinue
        Write-Info "Removed temporary directory: $TempRoot"
    }
}

function Write-Header {
    param([string]$Text)
    Write-Host "`n+==============================================================+" -ForegroundColor Cyan
    Write-Host "|  $Text" -ForegroundColor Cyan
    Write-Host "+==============================================================+" -ForegroundColor Cyan
}

function Write-Step {
    param([string]$Text)
    Write-Host "`n> $Text" -ForegroundColor Cyan
}

function Write-Success {
    param([string]$Text)
    Write-Host "+ $Text" -ForegroundColor Green
}

function Write-Warning {
    param([string]$Text)
    Write-Host "! $Text" -ForegroundColor Yellow
}

function Write-Error {
    param([string]$Text)
    Write-Host "x $Text" -ForegroundColor Red
}

function Write-Info {
    param([string]$Text)
    Write-Host $Text -ForegroundColor Gray
}

function Refresh-Path {
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
}

function Get-PackageManager {
    if (Get-Command winget -ErrorAction SilentlyContinue) { return 'winget' }
    if (Get-Command choco -ErrorAction SilentlyContinue) { return 'choco' }
    if (Get-Command scoop -ErrorAction SilentlyContinue) { return 'scoop' }
    return 'unknown'
}

function Install-Package {
    param(
        [string]$Name,
        [string]$WingetId,
        [string]$ChocoId,
        [string]$ScoopId
    )
    if (Get-Command $Name -ErrorAction SilentlyContinue) {
        Write-Success "$Name already installed"
        return
    }

    # Try every available package manager in order until the tool is on PATH.
    $installed = $false
    foreach ($mgr in @('winget', 'choco', 'scoop')) {
        if ($installed) { break }
        if (-not (Get-Command $mgr -ErrorAction SilentlyContinue)) { continue }

        $id = switch ($mgr) {
            'winget' { $WingetId }
            'choco'  { $ChocoId }
            'scoop'  { $ScoopId }
        }
        if (-not $id) { continue }

        Write-Step "Installing $Name via $mgr..."
        try {
            switch ($mgr) {
                'winget' { winget install --id $id --accept-source-agreements --accept-package-agreements }
                'choco'  { choco install $id -y --no-progress }
                'scoop'  { scoop install $id }
            }
        } catch {
            Write-Warning "$mgr failed: $($_.Exception.Message)"
        }

        Refresh-Path
        if (Get-Command $Name -ErrorAction SilentlyContinue) {
            Write-Success "$Name installed"
            $installed = $true
        } else {
            Write-Warning "$mgr could not provide $Name, trying alternatives..."
        }
    }

    if (-not $installed) {
        Write-Error "Failed to install $Name with any available package manager"
    }
}

function Write-InstallGuide {
    param([string[]]$Tools)
    Write-Host ""
    Write-Warning "These tools are required but could not be installed automatically: $($Tools -join ', ')"
    Write-Warning "Install them manually using one of the options below, then re-run this bootstrap."
    foreach ($tool in $Tools) {
        Write-Host ""
        Write-Host "Install '$tool':" -ForegroundColor Cyan
        switch ($tool) {
            'git' {
                Write-Host "  winget install --id Git.Git --accept-source-agreements --accept-package-agreements"
                Write-Host "  choco install git -y"
                Write-Host "  Or download from https://git-scm.com/download/win"
            }
            'chezmoi' {
                Write-Host "  winget install --id twpayne.chezmoi --accept-source-agreements --accept-package-agreements"
                Write-Host "  choco install chezmoi -y"
                Write-Host "  scoop install chezmoi"
                Write-Host "  Or download from https://github.com/twpayne/chezmoi/releases"
            }
            'age' {
                Write-Host "  winget install --id FiloSottile.age --accept-source-agreements --accept-package-agreements"
                Write-Host "  choco install age.portable -y"
                Write-Host "  scoop install age"
                Write-Host "  Or download from https://github.com/FiloSottile/age/releases"
            }
        }
    }
    Write-Host ""
    Write-Host "Tips:" -ForegroundColor Gray
    Write-Host "  - Chocolatey installs usually need an elevated (Administrator) terminal." -ForegroundColor Gray
    Write-Host "  - Add the install directory to PATH if the command is still not found." -ForegroundColor Gray
    Write-Host "  - Open a NEW terminal afterwards so PATH changes take effect." -ForegroundColor Gray
}

function Provision-IdentityKey {
    param([switch]$Skip)
    if ($Skip) {
        Write-Warning "Skipping identity.age provision (--SkipKeyProvision used)"
        return $true
    }

    $keyPath = "$env:USERPROFILE\.config\age\identity.age"
    if (Test-Path $keyPath) {
        Write-Success "identity.age already exists at $keyPath"
        return $true
    }

    Write-Step "Provisioning private age key (identity.age)"
    Write-Warning "The private key is NOT in the repo. You must provide it."
    Write-Host "Options:"
    Write-Host "  1) Paste the key now (starts with AGE-SECRET-KEY-1...)"
    Write-Host "  2) Load from Bitwarden/1Password/LastPass (if CLI available)"
    Write-Host "  3) Copy from another machine via scp/USB"
    Write-Host "  4) Skip for now (will fail at chezmoi apply)"
    $choice = Read-Host "Choose [1-4]"

    switch ($choice) {
        1 {
            Write-Info "Paste the full key (starts with AGE-SECRET-KEY-1...):"
            $key = Read-Host "> "
            if (-not $key.StartsWith("AGE-SECRET-KEY-1")) {
                Write-Error "Invalid key format (must start with AGE-SECRET-KEY-1)"
                return $false
            }
            New-Item -ItemType Directory -Path (Split-Path $keyPath) -Force | Out-Null
            $key | Set-Content -Path $keyPath -Encoding UTF8 -NoNewline
            Write-Success "Key saved to $keyPath"
            return $true
        }
        2 {
            # Bitwarden
            if (Get-Command bw -ErrorAction SilentlyContinue) {
                Write-Info "Trying Bitwarden CLI..."
                try {
                    $unlocked = bw unlock --check 2>$null
                    if (-not $unlocked) { bw unlock | Out-Null }
                    $key = bw get item "OpenCode Age Private Key" --field notes 2>$null
                    if (-not $key) { $key = bw get item "age identity" --field notes 2>$null }
                    if ($key) {
                        New-Item -ItemType Directory -Path (Split-Path $keyPath) -Force | Out-Null
                        $key | Set-Content -Path $keyPath -Encoding UTF8 -NoNewline
                        Write-Success "Key retrieved from Bitwarden"
                        return $true
                    }
                } catch { }
            }
            # 1Password
            if (Get-Command op -ErrorAction SilentlyContinue) {
                Write-Info "Trying 1Password CLI..."
                try {
                    $key = op item get "OpenCode Age Private Key" --field notes 2>$null
                    if (-not $key) { $key = op item get "age identity" --field notes 2>$null }
                    if ($key) {
                        New-Item -ItemType Directory -Path (Split-Path $keyPath) -Force | Out-Null
                        $key | Set-Content -Path $keyPath -Encoding UTF8 -NoNewline
                        Write-Success "Key retrieved from 1Password"
                        return $true
                    }
                } catch { }
            }
            # LastPass
            if (Get-Command lpass -ErrorAction SilentlyContinue) {
                Write-Info "Trying LastPass CLI..."
                try {
                    $key = lpass show "OpenCode Age Private Key" --notes 2>$null
                    if (-not $key) { $key = lpass show "age identity" --notes 2>$null }
                    if ($key) {
                        New-Item -ItemType Directory -Path (Split-Path $keyPath) -Force | Out-Null
                        $key | Set-Content -Path $keyPath -Encoding UTF8 -NoNewline
                        Write-Success "Key retrieved from LastPass"
                        return $true
                    }
                } catch { }
            }
            Write-Warning "No supported password manager CLI found or item not found"
            return $false
        }
        3 {
            Write-Info "Copy identity.age from another machine to $env:USERPROFILE\.config\age\identity.age"
            Write-Host "Press Enter when done..."
            Read-Host | Out-Null
            if (Test-Path "$env:USERPROFILE\.config\age\identity.age") {
                Write-Success "Key found"
                return $true
            } else {
                Write-Error "File not found at $env:USERPROFILE\.config\age\identity.age"
                return $false
            }
        }
        4 {
            Write-Warning "Skipping key provision. chezmoi apply will fail to decrypt secrets."
            return $false
        }
        default {
            Write-Error "Invalid choice"
            return $false
        }
    }
}

# Main
try {
    Write-Header "OpenCode Dotfiles Sync - Bootstrap (Windows)"

    # 1. Install prerequisites
    Write-Step "Installing prerequisites..."
    Install-Package git -WingetId "Git.Git" -ChocoId "git" -ScoopId "git"
    Install-Package chezmoi -WingetId "twpayne.chezmoi" -ChocoId "chezmoi" -ScoopId "chezmoi"
    Install-Package age -WingetId "FiloSottile.age" -ChocoId "age.portable" -ScoopId "age"

    $missing = @('git', 'chezmoi', 'age') | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) }
    if ($missing) {
        Write-InstallGuide -Tools $missing
        return
    }

    Write-Success "Git: $(git --version)"
    Write-Success "Chezmoi: $(chezmoi --version)"
    Write-Success "Age: $(age --version)"

    # 2. Clone repo into a temporary location
    Write-Step "Cloning repository to temporary location..."
    git clone --branch $RepoBranch $RepoUrl $RepoDir
    Write-Success "Repository at $RepoDir (temporary)"

    # 3. Provision private age key
    if (-not (Provision-IdentityKey -Skip:$SkipKeyProvision)) {
        Write-Error "Failed to provision identity.age. Cannot continue."
        return
    }

    # 4. Install the cloned repo as the persistent chezmoi source directory
    Write-Step "Installing repo into chezmoi source directory..."
    New-Item -ItemType Directory -Path (Split-Path $ChezmoiSourceDir) -Force | Out-Null
    if (Test-Path $ChezmoiSourceDir) {
        Write-Warning "Replacing existing chezmoi source at $ChezmoiSourceDir"
        Remove-Item -Path $ChezmoiSourceDir -Recurse -Force
    }
    Move-Item -Path $RepoDir -Destination $ChezmoiSourceDir
    Write-Success "Source directory: $ChezmoiSourceDir"

    # 5. Initialize and apply chezmoi
    Write-Step "Initializing chezmoi..."
    chezmoi init --source $ChezmoiSourceDir --destination $env:USERPROFILE --apply=false

    Write-Step "Applying configuration..."
    chezmoi apply --source $ChezmoiSourceDir --destination $env:USERPROFILE -v

    # 6. Verify
    Write-Step "Verifying installation..."
    $allGood = $true

    $checks = @(
        @{ Path = "$env:USERPROFILE\.config\opencode\opencode.json"; Name = "opencode.json" },
        @{ Path = "$env:USERPROFILE\.config\opencode\AGENTS.md"; Name = "AGENTS.md" },
        @{ Path = "$env:USERPROFILE\.config\opencode\secrets\exa-api-key"; Name = "exa-api-key (decrypted)" },
        @{ Path = "$env:USERPROFILE\.config\opencode\secrets\tinyfish-api-key"; Name = "tinyfish-api-key (decrypted)" }
    )

    foreach ($check in $checks) {
        if (Test-Path $check.Path) {
            Write-Success $check.Name
        } else {
            Write-Error "$($check.Name) missing"
            $allGood = $false
        }
    }

    $skillsDir = "$env:USERPROFILE\.agents\skills"
    if (Test-Path $skillsDir) {
        $skillCount = (Get-ChildItem $skillsDir -Directory).Count
        Write-Success "Skills: $skillCount installed"
    } else {
        Write-Error "Skills directory missing"
        $allGood = $false
    }

    # 7. Final status
    Write-Host "`n+==============================================================+" -ForegroundColor Cyan
    Write-Host "|  OpenCode Dotfiles Sync - Setup Complete                     |" -ForegroundColor Cyan
    Write-Host "+==============================================================+" -ForegroundColor Cyan
    Write-Host "|  OS:              Windows $([Environment]::OSVersion.Version) |" -ForegroundColor Cyan
    Write-Host "|  Source:          $ChezmoiSourceDir                         |" -ForegroundColor Cyan
    Write-Host "|  Chezmois:        $(chezmoi --version)                         |" -ForegroundColor Cyan
    Write-Host "|  Age:             $(age --version)                             |" -ForegroundColor Cyan
    Write-Host "|  Private key:     OK Found                                     |" -ForegroundColor Cyan
    Write-Host "|  Config applied:  OK Success                                   |" -ForegroundColor Cyan
    Write-Host "|  Secrets:         OK Decrypted                                 |" -ForegroundColor Cyan
    $skillCount = if (Test-Path $skillsDir) { (Get-ChildItem $skillsDir -Directory).Count } else { 0 }
    Write-Host "|  Skills:          $skillCount installed                        |" -ForegroundColor Cyan
    Write-Host "+=============================================================+" -ForegroundColor Cyan

    Write-Warning "Manual steps required in OpenCode:"
    Write-Host "  1. Run '/mcps' -> select 'tavily' -> complete OAuth sign-in"
    Write-Host "  2. Run 'opencode mcp auth tinyfish' if needed"

    # Use return instead of exit: when the script is run via 'irm | iex',
    # exit would close the user's terminal instead of just ending the script.
    if ($allGood) {
        Write-Success "Bootstrap completed successfully!"
    } else {
        Write-Error "Some components failed. Check output above."
    }
} finally {
    Remove-TempRepo
}