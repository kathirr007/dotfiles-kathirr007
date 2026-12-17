# dotfiles-kathirr007

Common dotfiles for OpenCode configuration sync (chezmoi + age encryption) and standalone search-MCP setup across AI tools.

## Contents

- [Repository structure](#repository-structure)
- [Quick start](#quick-start)
- [OpenCode configuration (chezmoi + age)](#opencode-configuration-chezmoi--age)
- [Scripts](#scripts)
- [Search provider setup (standalone)](#search-provider-setup-standalone)
- [Troubleshooting](#troubleshooting)

---

## Repository structure

```
<repo-root>/
├── .chezmoirc.toml              # chezmoi config
├── .chezmoiignore               # Ignore patterns (secrets excluded)
├── age-keys/
│   └── recipient.age            # Age public key (encrypts secrets)
├── dot_config/
│   ├── age/
│   │   └── recipient.age        # -> ~/.config/age/recipient.age
│   └── opencode/
│       ├── opencode.json.tmpl   # Template with {file:secrets/...} refs
│       ├── AGENTS.md            # Web access fallback chain
│       └── secrets/
│           ├── exa-api-key.age      # Encrypted Exa key
│           └── tinyfish-api-key.age # Encrypted TinyFish key
├── agents/skills/               # OpenCode skills
├── dot_agents/skills/           # Duplicate skills tree (chezmoi target)
├── scripts/
│   ├── bootstrap.sh             # Universal bootstrap (Linux/macOS/Termux)
│   ├── bootstrap.ps1            # Universal bootstrap (Windows)
│   ├── setup-opencode-secondary.sh   # Linux/macOS secondary drive
│   ├── setup-opencode-secondary.ps1  # Windows secondary drive
│   ├── setup-search-configs.sh/.ps1/.bat  # Search MCP launcher
│   └── setup-search-configs.js   # Cross-platform search setup core
│   └── update-opencode.sh       # Termux OpenCode CLI updater (curl | bash)
├── .config/age/                 # Local only (gitignored)
│   ├── identity.age             # Private key — copy to new machines manually
│   └── recipient.age            # Public key
└── README.md
```

> Replace `<repo-root>` with the path where you cloned this repo.

---

## Quick start

### One-command bootstrap (Linux/macOS/Termux)

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.sh | bash
```

### One-command bootstrap (Windows PowerShell)

```powershell
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.ps1 | iex
```

### Termux — update OpenCode CLI

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/update-opencode.sh | bash
curl -fsSL ... | bash -s -- 2.3.0     # specific version
curl -fsSL ... | bash -s -- --force   # force re-download
```

> The bootstrap installs prerequisites (git, chezmoi, age), clones this repo, helps you provision the private `identity.age` key, backs up your existing OpenCode config, and applies everything via chezmoi.

---

## OpenCode configuration (chezmoi + age)

This repo manages OpenCode configuration (MCP servers, skills, fallback chain) and syncs it across machines using **chezmoi** with **age encryption** for secrets.

### Prerequisites

| Platform | Command |
|----------|---------|
| Windows | `winget install --id twpayne.chezmoi --id FiloSottile.age` |
| Debian/Ubuntu | `sudo apt update && sudo apt install -y chezmoi age` |
| Arch | `sudo pacman -S chezmoi age` |
| Fedora | `sudo dnf install chezmoi age` |
| macOS | `brew install chezmoi age` |

### 1. New machine setup

```bash
# A. Copy the private age key (REQUIRED — decrypts secrets)
mkdir -p ~/.config/age
cp <source>/identity.age ~/.config/age/identity.age   # from main machine or password manager

# B. Initialize & apply
chezmoi init --source "<repo-root>" --destination "$HOME" --apply=false
chezmoi apply --source "<repo-root>" --destination "$HOME" -v

# C. Verify
opencode mcp list   # should show: exa, parallel, tavily, tinyfish = connected
```

> `identity.age` (private key) is **not** in the repo. Copy it manually from your main machine or password manager. Store it in your password manager (Bitwarden/1Password) for easy new-machine setup.

### 2. Daily workflow (any machine)

```bash
cd <repo-root>

# See pending changes
chezmoi diff

# Edit OpenCode config (edits dot_config/opencode/opencode.json.tmpl)
chezmoi edit ~/.config/opencode/opencode.json

# Rotate a secret (optional)
age -r $(cat ~/.config/age/recipient.age) -o dot_config/opencode/secrets/exa-api-key.age dot_config/opencode/secrets/exa-api-key

# Add a new file, then commit & push
chezmoi add <new-file-path>
chezmoi git add .
chezmoi git commit -m "descriptive message"
chezmoi git push
```

### 3. Pull latest changes (other machines)

```bash
chezmoi update   # pulls git changes, applies templates, auto-decrypts .age files
```

### 4. Per-machine post-setup

| Task | Command |
|------|---------|
| Tavily MCP OAuth | `/mcps` in OpenCode → select `tavily` → sign in |
| TinyFish MCP auth | `opencode mcp auth tinyfish` (if keyless fails) |
| Verify MCP servers | `opencode mcp list` |

### 5. Quick reference

| Task | Command |
|------|---------|
| Edit OpenCode config | `chezmoi edit ~/.config/opencode/opencode.json` |
| View pending changes | `chezmoi diff` |
| Force re-apply | `chezmoi apply -v` |
| Check status | `chezmoi status` |

### 6. Key management

```
~/.config/age/
├── identity.age   # PRIVATE — decrypts secrets (copy manually to each machine)
└── recipient.age  # PUBLIC — encrypts secrets (safe in repo, auto-synced)
```

**Troubleshooting**

| Issue | Fix |
|-------|-----|
| Secrets not decrypting | Ensure `identity.age` is at `~/.config/age/identity.age` |
| Template changes not reflecting | Run `chezmoi apply` after editing `.tmpl` files |
| "file not in destination" error | Use `chezmoi add` with correct source path (`dot_` prefix) |
| Tavily MCP still keyless | Run `/mcps` in OpenCode, select `tavily`, complete OAuth sign-in |

---

## Scripts

| Script | Platform | Purpose |
|--------|----------|---------|
| `scripts/bootstrap.sh` | Linux/macOS/Termux | Universal bootstrap — installs prereqs, clones repo, provisions age key, applies config |
| `scripts/bootstrap.ps1` | Windows | Same as above with `-Keep`/`-Merge`/`-Restore`/`-BackupOnly`/`-ListBackups`/`-SkipBackup` |
| `scripts/setup-opencode-secondary.sh` | Linux/macOS | Secondary drive/partition setup |
| `scripts/setup-opencode-secondary.ps1` | Windows | Secondary drive setup (e.g. K:) |
| `scripts/setup-search-configs.sh` | Linux/macOS/Termux | Search MCP launcher (installs Node if missing) |
| `scripts/setup-search-configs.ps1` | Windows | Search MCP launcher (PowerShell) |
| `scripts/setup-search-configs.bat` | Windows | Search MCP launcher (double-click) |
| `scripts/setup-search-configs.js` | Cross-platform | Search setup core — configures Exa, TinyFish, Tavily, Parallel across 12 AI tools |
| `scripts/update-opencode.sh` | Termux | Reinstalls latest OpenCode CLI with Termux glibc patch (`curl \| bash`) |

**Bootstrap flags** (`bootstrap.sh`; pipe with `bash -s -- --flag`):

| Option | Effect |
|--------|--------|
| `--keep` | Keep new config; skip post-apply prompt |
| `--merge` | Merge backup into new config (local-only keys kept) |
| `--restore [dir]` | Restore a backup and exit (latest by default) |
| `--backup-only` | Back up current config and exit |
| `--list-backups` | List available backups |
| `--skip-backup` | Do not back up before applying |

Backups stored at `~/.local/share/opencode-backups` (Linux/macOS/Termux) or `%LOCALAPPDATA%\opencode-backups` (Windows).

---

## Search provider setup (standalone)

A **standalone** alternative to the chezmoi sync. It reads/writes each tool's own config directly — no chezmoi, age, or repo-template dependency. Configures four search MCP servers: **Exa, TinyFish, Tavily, Parallel**. API keys are optional (keyless free tier or OAuth available).

### Supported tools

| Tool id | Tool | Config file | Root key |
|---------|------|-------------|----------|
| `opencode` | OpenCode | `~/.config/opencode/opencode.json` | `mcp.servers` |
| `claude-code` | Claude Code | `~/.claude.json` | `mcpServers` |
| `claude-desktop` | Claude Desktop | platform config dir | `mcpServers` |
| `cursor` | Cursor | `~/.cursor/mcp.json` | `mcpServers` |
| `copilot-cli` | Copilot CLI | `~/.copilot/mcp-config.json` | `mcpServers` |
| `copilot-vscode` | Copilot in VS Code | `Code/User/mcp.json` | `servers` |
| `codex` | OpenAI Codex | `~/.codex/config.toml` | `[mcp_servers.*]` |
| `kiro-cli` | Kiro CLI / IDE | `~/.kiro/settings/mcp.json` | `mcpServers` |
| `antigravity` | Google Antigravity | `~/.gemini/config/mcp_config.json` | `mcpServers` |
| `gemini-cli` | Gemini CLI | `~/.gemini/settings.json` | `mcpServers` |
| `windsurf` | Windsurf Cascade | `~/.codeium/windsurf/mcp_config.json` | `mcpServers` |
| `cline` | Cline | `~/.cline/data/settings/cline_mcp_settings.json` | `mcpServers` |

### Run it

**Linux / macOS / Termux**
```bash
./scripts/setup-search-configs.sh
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.sh | bash
```

**Windows**
```powershell
.\scripts\setup-search-configs.ps1
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.ps1 | iex
# or double-click scripts\setup-search-configs.bat
```

> Interactive prompts read from the real terminal even when piped. Arrow keys + space work normally. For non-interactive use pass `--tools` and `--only` (and optionally `--yes`).

### API key names

| Provider | Config id | Secret-file name | Environment variable |
|----------|-----------|------------------|----------------------|
| Exa | `exa` | `exa-api-key` | `EXA_API_KEY` |
| Tavily | `tavily` | `tavily-api-key` | `TAVILY_API_KEY` |
| TinyFish | `tinyfish` | `tinyfish-api-key` | `TINYFISH_API_KEY` |
| Parallel | `parallel` | `parallel-api-key` | `PARALLEL_API_KEY` |

**File format** — raw key on a single line, no prefix/quotes:
- ✅ `exa-secret-abc123`
- ❌ `exa:exa-secret-abc123`, `EXA_API_KEY=...`, `Authorization: Bearer ...`

### Non-interactive examples

```bash
# 3 tools, 2 providers, no prompts
node scripts/setup-search-configs.js --tools opencode,claude-code,cursor \
  --only exa,tavily --source exa=env:EXA_API_KEY --source tavily=none --yes

# One key from file, one persisted to env
node scripts/setup-search-configs.js --tools codex,kiro-cli --only exa,tinyfish \
  --source exa=file:~/keys/exa.key --source tinyfish=env:TINYFISH_API_KEY --persist-env --yes
```

> Existing configs are backed up to `~/.config/ai-search-setup/backups/<timestamp>/<tool>/` before a merge. Restart each tool afterwards; Tavily/Exa may still need OAuth sign-in.

---

## Pre-commit hooks (repo validation)

We use [pre-commit](https://pre-commit.com/) to validate commits.

```bash
pip3 install pre-commit
pre-commit install
```

Talisman (secrets detection) is installed separately:

- Windows: `winget install --id Thoughtworks.talisman`
- Linux/macOS: see `./run_talisman.sh`

<details>
<summary>Talisman reference</summary>
https://github.com/thoughtworks/talisman
</details>
