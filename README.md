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
│   ├── setup-opencode-search-mcp.sh/.ps1  # OpenCode-only search MCP setup (curl | bash)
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

**Latest version**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/update-opencode.sh | bash
```

**Specific version**

```bash
curl -fsSL ... | bash -s -- 2.3.0
```

**Force re-download**

```bash
curl -fsSL ... | bash -s -- --force
```

### OpenCode — Auto (free) model router

Adds `opencode/auto` to `/models` — a pseudo-model that picks the best zero-cost model for each prompt from connected providers (opencode/*, nvidia/*) and falls back on rate limits/errors.

**Remote (curl | bash)**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-auto-router.sh | bash
```

**Local clone**

```bash
./scripts/setup-opencode-auto-router.sh
```

### Android (root) — Private Space Quick Settings toggle

Single self-contained script (APK embedded, no build needed) for any rooted
AOSP phone with **Android 15+ and Private Space**. It checks whether the ROM
supports Private Space and whether Private Space has been created (printing
clear setup instructions if not), installs the app, grants both required
permissions, and adds the **Private Space** tile to Quick Settings while
keeping your existing tiles. Unlock uses the normal fingerprint/PIN prompt
and only unlocks Private Space — it does not open the Private Space screen.

**Remote one-liner (phone, root):**

```bash
su -c 'curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-private-space-toggle.sh | sh'
```

**From a local clone, or script already copied to Download:**

```bash
su -c 'sh /sdcard/Download/setup-private-space-toggle.sh'
```

From Termux the script can also self-elevate with `su`:

```bash
sh scripts/setup-private-space-toggle.sh
```

**Requires:** Android 15+ (API 35+) AOSP ROM with Private Space, root access,
and Private Space already created (Settings → Security & privacy → Private
Space → Set up Private Space). If the ROM lacks the feature or Private Space
hasn't been set up yet, the script explains why and makes no changes. Safe to
run again (idempotent).

### Android (Termux, root) — Play Integrity + Intune fix

**From a local clone**

```bash
sh scripts/playintegrity-fix.sh
```

**Preview only (dry run)**

```bash
sh scripts/playintegrity-fix.sh --dry-run
```

**Remote (download, then run)**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/playintegrity-fix.sh -o playintegrity-fix.sh && sh playintegrity-fix.sh
```

### Android (Termux, root) — Tailscale + Happ + Zscaler coexistence

**Diagnose**

```bash
sh scripts/android-3vpn-coexist.sh check
```

**Install (boot hook + watcher)**

```bash
sh scripts/android-3vpn-coexist.sh install
```

**Remote (download, then run check)**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/android-3vpn-coexist.sh -o android-3vpn-coexist.sh && sh android-3vpn-coexist.sh check
```

### OpenCode — add search MCPs (TinyFish · Tavily · Exa · Firecrawl)

OpenCode-only, single-file setup you can share: per provider choose OAuth/no-key, paste a key (stored under `secrets/`, referenced via `{file:...}`), or an env var (`{env:...}`). Backs up the config first, merges only `mcp.servers.<id>`.

**Linux / macOS / Termux (interactive)**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.sh | bash
```

**Linux / macOS / Termux (non-interactive)**

```bash
curl -fsSL .../setup-opencode-search-mcp.sh | bash -s -- --only exa,tavily --yes
```

**Windows PowerShell (interactive)**

```powershell
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.ps1 | iex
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

**A. Copy the private age key (REQUIRED — decrypts secrets)**

```bash
mkdir -p ~/.config/age
cp <source>/identity.age ~/.config/age/identity.age   # from main machine or password manager
```

**B. Initialize & apply**

```bash
chezmoi init --source "<repo-root>" --destination "$HOME" --apply=false
chezmoi apply --source "<repo-root>" --destination "$HOME" -v
```

**C. Verify**

```bash
opencode mcp list   # should show: exa, parallel, tavily, tinyfish = connected
```

> `identity.age` (private key) is **not** in the repo. Copy it manually from your main machine or password manager. Store it in your password manager (Bitwarden/1Password) for easy new-machine setup.

### 2. Daily workflow (any machine)

**See pending changes**

```bash
cd <repo-root>
chezmoi diff
```

**Edit OpenCode config** (edits `dot_config/opencode/opencode.json.tmpl`)

```bash
chezmoi edit ~/.config/opencode/opencode.json
```

**Rotate a secret (optional)**

```bash
age -r $(cat ~/.config/age/recipient.age) -o dot_config/opencode/secrets/exa-api-key.age dot_config/opencode/secrets/exa-api-key
```

**Add a new file, then commit & push**

```bash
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
| `scripts/setup-opencode-search-mcp.sh` | Linux/macOS/Termux | OpenCode-only: TinyFish/Tavily/Exa/Firecrawl MCPs via OAuth, pasted key, or env var (`curl \| bash`) |
| `scripts/setup-opencode-search-mcp.ps1` | Windows | Same for Windows PowerShell (`irm ... \| iex`) |
| `scripts/update-opencode.sh` | Termux | Reinstalls latest OpenCode CLI with Termux glibc patch (`curl \| bash`) |
| `scripts/setup-opencode-auto-router.sh` | Linux/macOS/Termux | Adds "Auto (free)" model to OpenCode — routes each prompt to best zero-cost model (opencode/* + nvidia/*) with fallback on rate limits/errors (`curl \| bash`) |
| `scripts/playintegrity-fix.sh` | Android (Termux, root) | Play Integrity STRONG + Intune compliance fixer — installs/updates TEESimulator (+canary for RKP keyboxes), refreshes keybox + Pixel fingerprint, covers work-profile apps, fixes HMA-OSS scope blocking the Company Portal broker, clears verdict caches, installs keybox auto-rotation watchdog. Idempotent/resumable; reboot-and-rerun when prompted. `--dry-run` previews, `--cleanup` deletes orphans/expired backups |
| `scripts/android-3vpn-coexist.sh` | Android (Termux, root) | Run Tailscale (root daemon) + Happ (main user) + Zscaler (work profile) simultaneously — auto-detects the service set (three-way with a work profile, two-way Tailscale+Happ without one; `WORK_PROFILE_ID`/`DISABLE_ZSCALER` override), fixes the CGNAT overlap (rule 450/table 1051 carves Zscaler's 100.64/16 to its tunnel while tailnet /32s stay on ts0), keeps tailscaled's main-table default on the physical network so Happ can't trap it, and verifies with per-UID route probes (representative proxied UIDs from each agent's ranges). Modes: `check [--strict]` (LIMITED without root), `apply`, `watch`, `install` (service.d boot hook), `uninstall`, `boot`. Root required except limited check |
| `scripts/setup-private-space-toggle.sh` | Android (root, AOSP 15+) | One-file setup (APK embedded) for the Private Space Quick Settings toggle — detects whether the ROM has Private Space and whether it's set up (with clear instructions if not), installs the app, grants `INTERACT_ACROSS_USERS` + `MODIFY_QUIET_MODE`, and adds the tile while preserving existing QS tiles. Unlock uses normal fingerprint/PIN and does not open Private Space UI. Idempotent (`curl \| sh`) |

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

> OpenCode only, and need **Firecrawl** instead of Parallel? Use the single-file `scripts/setup-opencode-search-mcp.sh` / `.ps1` (see Quick start above) — TinyFish, Tavily, Exa, Firecrawl with OAuth, pasted-key, or env-var auth.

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

**Linux / macOS / Termux — from a local clone**

```bash
./scripts/setup-search-configs.sh
```

**Linux / macOS / Termux — remote (curl | bash)**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.sh | bash
```

**Windows — from a local clone**

```powershell
.\scripts\setup-search-configs.ps1
```

**Windows — remote (irm | iex)**

```powershell
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.ps1 | iex
```

Or double-click `scripts\setup-search-configs.bat`.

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

**3 tools, 2 providers, no prompts**

```bash
node scripts/setup-search-configs.js --tools opencode,claude-code,cursor \
  --only exa,tavily --source exa=env:EXA_API_KEY --source tavily=none --yes
```

**One key from file, one persisted to env**

```bash
node scripts/setup-search-configs.js --tools codex,kiro-cli --only exa,tinyfish \
  --source exa=file:~/keys/exa.key --source tinyfish=env:TINYFISH_API_KEY --persist-env --yes
```

> Existing configs are backed up to `~/.config/ai-search-setup/backups/<timestamp>/<tool>/` before a merge. Restart each tool afterwards; Tavily/Exa may still need OAuth sign-in.

### OpenCode-only setup (shareable one-liner)

`scripts/setup-opencode-search-mcp.sh` / `.ps1` are the single-file, OpenCode-only variant — for sharing with friends. They configure **TinyFish, Tavily, Exa and Firecrawl** (instead of Parallel) in OpenCode only, merge just `mcp.servers.<id>`, and leave every other setting untouched. The person running the script supplies their own credentials — nothing secret is committed.

**Run it**

**Linux / macOS / Termux — remote (bash; needs python3 — auto-installed on Termux)**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.sh | bash
```

**Linux / macOS / Termux — local clone**

```bash
./scripts/setup-opencode-search-mcp.sh --only exa,tavily
```

**Windows PowerShell (interactive)**

```powershell
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.ps1 | iex
```

**Windows PowerShell — with flags** (download first; `iex` cannot take arguments easily)

```powershell
Invoke-WebRequest https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.ps1 -OutFile .\setup-opencode-search-mcp.ps1
.\setup-opencode-search-mcp.ps1 -Only exa,tavily -Yes
```

**Auth choices** (asked per provider; the runner sets their own secret):

| Choice | What happens |
|--------|--------------|
| OAuth / no key | Bare `remote` entry (Exa also sets `oauth: true`). Sign in later inside OpenCode with `/mcp` or `opencode mcp auth <name>` if the server asks. |
| Paste API key | Hidden prompt; key is stored in `<config-dir>/secrets/<id>-api-key` (mode `600` on Unix) and the config only references `{file:secrets/<id>-api-key}`. |
| Environment variable | Header uses `{env:<VAR>}` — the key stays in the shell environment that launches OpenCode. |
| Keep existing / Skip | Leave that provider's entry exactly as-is / don't touch it. |

| Provider | Config id | MCP URL | Env variable | Secret file |
|----------|-----------|---------|--------------|-------------|
| TinyFish | `tinyfish` | `https://agent.tinyfish.ai/mcp` | `TINYFISH_API_KEY` | `tinyfish-api-key` |
| Tavily | `tavily` | `https://mcp.tavily.com/mcp/` | `TAVILY_API_KEY` | `tavily-api-key` |
| Exa | `exa` | `https://mcp.exa.ai/mcp` | `EXA_API_KEY` | `exa-api-key` |
| Firecrawl | `firecrawl` | `https://mcp.firecrawl.dev/v2/mcp` | `FIRECRAWL_API_KEY` | `firecrawl-api-key` |

**Options** (`--flag` in bash, `-Flag` in PowerShell):

| Option | Effect |
|--------|--------|
| `--only a,b` | Providers to configure (default: all four) |
| `--auth p=oauth\|env\|env:VAR\|skip` | Non-interactive auth mode per provider, repeatable. Paste/keep are interactive-only. |
| `--yes` / `-y` | No prompts: every selected provider gets OAuth/no-key |
| `--config <path>` | Config file (default: auto-detect `opencode.jsonc`/`opencode.json` in `$OPENCODE_CONFIG_DIR` or `~/.config/opencode`) |
| `--dry-run` | Print the entries that would be written; change nothing |
| `--help` / `-h` | Show help |

**Non-interactive examples**

**Non-interactive, all providers OAuth/no-key**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.sh | bash -s -- --yes
```

**Per-provider auth modes**

```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.sh | bash -s -- --auth exa=env --auth firecrawl=env --auth tavily=oauth --auth tinyfish=skip
```

> The config is backed up to `<file>.bak.<timestamp>` before merging, and re-read afterwards to verify. Comments inside a `.jsonc` are lost on rewrite (the backup keeps the original). Afterwards restart OpenCode and check `opencode mcp list`; for env-var providers, export the variable(s) in the launching shell first. Keep `<config-dir>/secrets/` private — never commit it.

---

## Pre-commit hooks (repo validation)

We use [pre-commit](https://pre-commit.com/) to validate commits.

**Install pre-commit**

```bash
pip3 install pre-commit
```

**Enable the hook**

```bash
pre-commit install
```

Talisman (secrets detection) is installed separately:

- Windows: `winget install --id Thoughtworks.talisman`
- Linux/macOS: see `./run_talisman.sh`

<details>
<summary>Talisman reference</summary>
https://github.com/thoughtworks/talisman
</details>
