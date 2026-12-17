# Common Dotfiles for different needs

Dotfiles (Configuration files) for git, vscode, etc...

## Activate pre-commit hooks

We use pre-commit hooks to validate commits to the github repository.
To configure/set-up hooks we use the `.pre-commit-config.yaml` file. For example "check yaml" hook to ensure yaml files are correctly formatted before they are committed.

Following is the one time setup process to activate the pre-commit hook. But must be executed again if we add or modify validations in future.

- Install pre-commit if not already installed (requires python installed):

```
pip3 install pre-commit
```

- Install the git hook scripts:

```
pre-commit install
```

- If the above command fails try:

```
python -m pre_commit install
```

- Verification: On successful execution we should be able to see the file named `pre-commit` created in the path `.git/hooks` (The folder is usually hidden by default).

### Talisman installation pre-commit hook

- On Windows:

```
winget install --id Thoughtworks.talisman
```

- On Linux/macOS:

```
Look at ./run_talisman.sh to comprehend the install steps and install talisman as a git hook for this local repository by running the script.
```

If you want to learn more about talisman, please have a look at the official github page:
https://github.com/thoughtworks/talisman

---

## OpenCode Configuration Sync (chezmoi + age)

This repo manages OpenCode configuration (MCP servers, skills, web search fallback chain) and syncs it across machines using **chezmoi** with **age encryption** for secrets.

### Repository Structure

```
<repo-root>/
├── .chezmoirc.toml              # chezmoi config
├── .chezmoiignore               # Ignore patterns (secrets/ excluded)
├── age-keys/
│   └── recipient.age            # Age public key (encrypts secrets)
├── dot_config/
│   ├── age/
│   │   └── recipient.age        # Installed to ~/.config/age/recipient.age
│   ├── opencode/
│   │   ├── opencode.json.tmpl   # Template with {file:secrets/...} refs
│   │   ├── AGENTS.md            # 8-tier web access fallback chain
│   │   └── secrets/
│   │       ├── exa-api-key.age      # Encrypted Exa API key
│   │       └── tinyfish-api-key.age # Encrypted TinyFish API key
│   └── ...
├── agents/skills/               # 18 OpenCode skills
├── scripts/
│   ├── bootstrap.sh              # Universal bootstrap (Linux/macOS/Termux)
│   ├── bootstrap.ps1             # Universal bootstrap (Windows)
│   ├── setup-opencode-secondary.ps1  # Secondary Windows drive setup
│   ├── setup-opencode-secondary.sh   # Linux/macOS secondary setup
│   ├── setup-search-configs.js   # Cross-platform 4-provider search setup (Node.js core)
│   ├── setup-search-configs.sh   # Linux/macOS/Termux launcher (installs Node if missing)
│   ├── setup-search-configs.ps1  # Windows launcher (installs Node if missing)
│   └── setup-search-configs.bat  # Windows double-click launcher
├── .config/age/                 # Local only (gitignored)
│   ├── identity.age             # Private key (decrypts secrets) — COPY TO NEW MACHINES
│   └── recipient.age            # Public key (encrypts secrets)
└── ...
```

> **Note:** Replace `<repo-root>` with the actual path where you cloned this repository (e.g., `~/Development/dotfiles`, `/home/user/dotfiles`, `C:\Users\you\Development\dotfiles`).

### Prerequisites (per machine)

**Windows:**
```powershell
winget install --id twpayne.chezmoi --id FiloSottile.age
```

**Linux (Debian/Ubuntu):**
```bash
sudo apt update && sudo apt install -y chezmoi age
# Or via snap: sudo snap install chezmoi --classic
```

**Linux (Arch):**
```bash
sudo pacman -S chezmoi age
```

**Linux (Fedora):**
```bash
sudo dnf install chezmoi age
```

**macOS:**
```bash
brew install chezmoi age
```

### 1️⃣ New Machine Setup

```bash
# A. Copy private age key (REQUIRED - decrypts secrets)
mkdir -p ~/.config/age
# Copy from your main machine or password manager:
cp <source>/identity.age ~/.config/age/identity.age
# Windows PowerShell alternative:
# New-Item -ItemType Directory -Path "$env:USERPROFILE\.config\age" -Force
# Copy-Item "<source>\identity.age" "$env:USERPROFILE\.config\age\identity.age"

# B. Initialize & apply
# Replace <repo-root> with your actual repo path
chezmoi init --source "<repo-root>" --destination "$HOME" --apply=false
chezmoi apply --source "<repo-root>" --destination "$HOME" -v
# Windows PowerShell:
# chezmoi init --source "<repo-root>" --destination "$env:USERPROFILE" --apply=false
# chezmoi apply --source "<repo-root>" --destination "$env:USERPROFILE" -v

# C. Verify
opencode mcp list
# Should show: exa, parallel, tavily, tinyfish = connected
```

> **Note:** `identity.age` (private key) is NOT in the repo. Copy manually from your main machine or password manager.

### 2️⃣ When You Change Something (any machine)

```bash
cd <repo-root>

# 1. See what changed
chezmoi diff

# 2. Edit configs (templates in dot_config/)
chezmoi edit ~/.config/opencode/opencode.json   # edits dot_config/opencode/opencode.json.tmpl

# 3. Rotate secrets (if needed)
#    Edit plaintext secret:
#    Linux/macOS: $EDITOR dot_config/opencode/secrets/exa-api-key
#    Windows:     notepad dot_config/opencode/secrets/exa-api-key
#    Re-encrypt:
age -r $(cat ~/.config/age/recipient.age) -o dot_config/opencode/secrets/exa-api-key.age dot_config/opencode/secrets/exa-api-key
# Windows PowerShell:
# age -r (cat ~/.config/age/recipient.age) -o dot_config/opencode/secrets/exa-api-key.age dot_config/opencode/secrets/exa-api-key

# 4. Add new files if any
chezmoi add <new-file-path>

# 5. Commit & push
chezmoi git add .
chezmoi git commit -m "descriptive message"
chezmoi git push
```

### 3️⃣ Pull Latest Changes (other machines)

```bash
chezmoi update
# Pulls git changes, applies templates, auto-decrypts .age files using local identity.age
```

### 4️⃣ Per-Machine Post-Setup

| Task | Command |
|------|---------|
| Tavily MCP OAuth | `/mcps` in OpenCode → select `tavily` → sign in |
| TinyFish MCP auth | `opencode mcp auth tinyfish` (if keyless fails) |
| Verify all MCP servers | `opencode mcp list` |

### 5️⃣ Quick Reference

| Task | Command |
|------|---------|
| Edit OpenCode config | `chezmoi edit ~/.config/opencode/opencode.json` |
| View pending changes | `chezmoi diff` |
| Force re-apply | `chezmoi apply -v` |
| Check status | `chezmoi status` |
| Add new secret | 1. Edit plaintext in `dot_config/opencode/secrets/` → 2. `age -r <pubkey> -o file.age file` → 3. `chezmoi add file.age` |

### 6️⃣ Key Management

```
~/.config/age/
├── identity.age      # PRIVATE - decrypts secrets (COPY TO EACH MACHINE MANUALLY)
└── recipient.age     # PUBLIC - encrypts secrets (safe in repo, auto-synced)
```

**Store `identity.age` in your password manager (Bitwarden/1Password) for easy new-machine setup.**

### 7️⃣ Secondary Machine/Drive Quick Setup

```bash
# Linux/macOS secondary drive/partition:
chezmoi init --source "<repo-root>" --destination "/mnt/secondary/home/user" --apply=false
chezmoi apply --source "<repo-root>" --destination "/mnt/secondary/home/user" -v

# Windows secondary drive (e.g., K:):
# PowerShell:
chezmoi init --source "<repo-root>" --destination "K:\Users\Admin" --apply=false
chezmoi apply --source "<repo-root>" --destination "K:\Users\Admin" -v

# Or use the helper scripts:
# Windows: .\scripts\setup-opencode-secondary.ps1
# Linux/macOS: ./scripts/setup-opencode-secondary.sh
```

> **Note:** Replace `<repo-root>` with your actual repo path and adjust the destination path for your secondary machine/drive.

### Troubleshooting

| Issue | Fix |
|-------|-----|
| Secrets not decrypting | Ensure `identity.age` is at `~/.config/age/identity.age` |
| Template changes not reflecting | Run `chezmoi apply` after editing `.tmpl` files |
| "file not in destination" error | Use `chezmoi add` with correct source path (`dot_` prefix) |
| Tavily MCP still keyless | Run `/mcps` in OpenCode, select `tavily`, complete OAuth sign-in |

### Scripts

- `scripts/bootstrap.sh` — **Universal bootstrap (Linux/macOS/Termux)** — clones repo, installs prerequisites, provisions age key, backs up the existing OpenCode config, applies config
- `scripts/bootstrap.ps1` — **Universal bootstrap (Windows)** — same as above with `-Keep`/`-Merge`/`-Restore`/`-BackupOnly`/`-ListBackups`/`-SkipBackup` options
- `scripts/setup-opencode-secondary.ps1` — Windows secondary drive setup with verification
- `scripts/setup-opencode-secondary.sh` — Linux/macOS secondary setup
- `scripts/setup-search-configs.js` — **Standalone, cross-platform search setup core** — configures the four search MCP servers (Exa, TinyFish, Tavily, Parallel) across 12 AI tools with multiselect and optional API keys
- `scripts/setup-search-configs.sh` / `.ps1` / `.bat` — launchers that install Node.js 16+ if missing, then run the core script
- `scripts/update-opencode.sh` — **Termux-only OpenCode updater** — reinstalls the latest OpenCode CLI with the Termux glibc patch, installs missing packages, and configures the model router (no `chmod +x` needed — pipe straight to `bash`)

### 8️⃣ One-Command Bootstrap (Easiest)

**Linux/macOS/Termux:**
```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.sh | bash
```

**Windows PowerShell:**
```powershell
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.ps1 | iex
```

**Termux — update OpenCode CLI:**
```bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/update-opencode.sh | bash
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/update-opencode.sh | bash -s -- 2.3.0   # specific version
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/update-opencode.sh | bash -s -- --force   # force re-download
```

> **What the bootstrap does automatically:**
> 1. Detects the package manager (apt, dnf, pacman, brew, Termux `pkg`, or winget/choco/scoop on Windows) and installs prerequisites (git, chezmoi, age) — with a manual install guide if something cannot be installed
> 2. Clones this repository
> 3. Helps you provision the private `identity.age` key (paste, password manager, or copy)
> 4. Backs up your existing `~/.config/opencode` before touching it
> 5. Initializes chezmoi and applies all OpenCode configuration
> 6. Offers to merge or restore the previous config, then verifies all components (configs, secrets, skills, MCP servers)
> 7. Outputs a status report with manual steps needed and leaves the terminal open

**Config backup options** (`bootstrap.sh` flags; when piping use `bash -s -- --merge` etc. `bootstrap.ps1` has the equivalent `-Keep`, `-Merge`, `-Restore [-RestoreDir <dir>]`, `-BackupOnly`, `-ListBackups`, `-SkipBackup`):

| Option | Effect |
|---|---|
| `--keep` | Keep the newly applied config (skip the post-apply prompt) |
| `--merge` | Merge the backed-up config into the new one (restores local-only files, deep-merges `opencode.json`) |
| `--restore [dir]` | Restore a backup and exit (latest by default) |
| `--backup-only` | Back up the current config and exit |
| `--list-backups` | List available backups |
| `--skip-backup` | Do not back up before applying |

> Backups are stored in `~/.local/share/opencode-backups` (Linux/macOS/Termux) or `%LOCALAPPDATA%\opencode-backups` (Windows).

> **Prerequisites for bootstrap:** Internet access, admin/sudo for package installs (not needed on Termux), and the private `identity.age` key (from password manager or primary machine).

---

## Search Provider Setup (standalone, all four search configs, all major AI tools)

This is a **standalone** alternative to the chezmoi-backed sync above. It reads/writes each tool's own config directly, with **no chezmoi, age, or repo-template dependency**. It configures the four MCP servers used for web access: **Exa, TinyFish, Tavily and Parallel**. API keys are optional — every provider also works keyless (free tier) or via OAuth.

**Supported tools** (`--list-tools` prints their config paths):

| Tool id | Tool | Config file | Root key |
|---|---|---|---|
| `opencode` | OpenCode | `~/.config/opencode/opencode.json` | `mcp.servers` |
| `claude-code` | Claude Code | `~/.claude.json` | `mcpServers` |
| `claude-desktop` | Claude Desktop | platform config dir | `mcpServers` |
| `cursor` | Cursor | `~/.cursor/mcp.json` | `mcpServers` |
| `copilot-cli` | Copilot CLI | `~/.copilot/mcp-config.json` | `mcpServers` |
| `copilot-vscode` | Copilot in VS Code | user `Code/User/mcp.json` | `servers` |
| `codex` | OpenAI Codex / ChatGPT | `~/.codex/config.toml` | `[mcp_servers.*]` |
| `kiro-cli` | Kiro CLI / IDE | `~/.kiro/settings/mcp.json` | `mcpServers` |
| `antigravity` | Google Antigravity | `~/.gemini/config/mcp_config.json` | `mcpServers` |
| `gemini-cli` | Gemini CLI | `~/.gemini/settings.json` | `mcpServers` |
| `windsurf` | Windsurf Cascade | `~/.codeium/windsurf/mcp_config.json` | `mcpServers` |
| `cline` | Cline | `~/.cline/data/settings/cline_mcp_settings.json` | `mcpServers` |

**Run it (the launcher checks/installs Node.js first):**

```bash
# Linux / macOS / Termux
./scripts/setup-search-configs.sh
curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.sh | bash
```

```powershell
# Windows
.\scripts\setup-search-configs.ps1
irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.ps1 | iex
# Or double-click scripts\setup-search-configs.bat
```

**Flow:** multiselect which tools → multiselect which providers → for each provider choose how to supply the key (all optional) → back up each touched config → merge only the four server entries → verify.

> **Interactive selection:** even when launched through a pipe (`curl … | bash` / `irm … | iex`), the prompts read from the real terminal (`/dev/tty` on Linux/macOS/Termux), so arrow keys + space work normally. You can also type numbers separated by commas (e.g. `1,3`). **At least one option must be selected** in both multiselect steps before the script continues. If no terminal is available at all, pass `--tools` and `--only` (and optionally `--yes`) instead.

### API key names (use these exact names)

Every provider has two canonical names. Use the **secret-file name** when storing keys in files, and the **environment variable name** when using the environment option:

| Provider | Config id (`--only` / `--source` / `--tools` value) | Secret-file name (central store and OpenCode `secrets/`) | Environment variable | HTTP header written to configs |
|---|---|---|---|---|
| Exa | `exa` | `exa-api-key` | `EXA_API_KEY` | `x-api-key: <key>` |
| Tavily | `tavily` | `tavily-api-key` | `TAVILY_API_KEY` | `Authorization: Bearer <key>` |
| TinyFish | `tinyfish` | `tinyfish-api-key` | `TINYFISH_API_KEY` | `X-API-Key: <key>` |
| Parallel | `parallel` | `parallel-api-key` | `PARALLEL_API_KEY` | `Authorization: Bearer <key>` |

In short: `exa → exa-api-key / EXA_API_KEY`, `tavily → tavily-api-key / TAVILY_API_KEY`, `tinyfish → tinyfish-api-key / TINYFISH_API_KEY`, `parallel → parallel-api-key / PARALLEL_API_KEY`.

**When a key is provided in a file** (interactive option `2` or `--source <provider>=file:<path>`):

- The file must contain **only the raw API key on a single line** — no `provider:` prefix, no `KEY=value` assignment, no quotes, and no `Bearer ` prefix. Surrounding whitespace is trimmed automatically.
- ✅ Good: `exa-secret-abc123`
- ❌ Bad: `exa:exa-secret-abc123`, `EXA_API_KEY=exa-secret-abc123`, `Authorization: Bearer exa-secret-abc123`
- Use **one file per provider**. A tidy layout is a folder of files named after the secret-file names above:

  ```text
  ~/keys/
  ├── exa-api-key        # exa-secret-abc123
  ├── tavily-api-key     # tvly-abc123
  ├── tinyfish-api-key   # tf-abc123
  └── parallel-api-key   # papi-abc123
  ```

  then reference each path explicitly:

  ```bash
  --source exa=file:~/keys/exa-api-key \
  --source tavily=file:~/keys/tavily-api-key \
  --source tinyfish=file:~/keys/tinyfish-api-key \
  --source parallel=file:~/keys/parallel-api-key
  ```

- The script copies each value into `~/.config/ai-search-setup/secrets/<secret-file name>` (mode `0600`) and, for OpenCode, into `~/.config/opencode/secrets/<secret-file name>` so its `{file:secrets/<secret-file name>}` reference resolves.

**When using environment variables**, set exactly the names in the table (or let `--persist-env` write them for you). Do **not** include the `Bearer ` prefix in the value — the script adds it for Tavily and Parallel. Values retrieved from a password manager are treated the same as inline/file: raw key only.

**Key-source options per provider:**

| Option | What it does |
|---|---|
| Paste inline | Hidden prompt; key goes to `~/.config/ai-search-setup/secrets/<provider>-api-key` (mode `0600`). OpenCode gets `{file:secrets/...}`; other tools get the value in their own config (mode `0600` on Unix) |
| Read from a file | Copies the raw single-line key from a path you give into the central secret store (see **API key names** above for file names and content format) |
| Environment variable | Uses the tool's native syntax (`{env:VAR}`, `${VAR}`, `${env:VAR}`); Codex uses `env_http_headers` / `bearer_token_env_var`; can persist to shell profile / Windows user environment |
| Password manager CLI | Retrieves via `op read` (1Password) or `bw get password` (Bitwarden) |
| Keep existing | Leaves the current provider entry untouched |
| No key / OAuth | Keyless free tier; Exa enables OAuth in OpenCode, Tavily uses `/mcps` sign-in |

**Non-interactive examples:**

```bash
# Configure 3 tools, two providers, no prompts
node scripts/setup-search-configs.js --tools opencode,claude-code,cursor \
  --only exa,tavily --source exa=env:EXA_API_KEY --source tavily=none --yes

# One key from a file, another persisted to the environment
node scripts/setup-search-configs.js --tools codex,kiro-cli --only exa,tinyfish \
  --source exa=file:~/keys/exa.key --source tinyfish=env:TINYFISH_API_KEY --persist-env --yes
```

> Notes: every existing config is backed up to `~/.config/ai-search-setup/backups/<timestamp>/<tool>/` before a merge, so unrelated settings are preserved. Tools without native env-var expansion (Claude Desktop, Gemini CLI, Cline) receive the resolved key as a literal value in their config file — keep that file private. Restart each tool afterwards; Tavily/Exa may still need an OAuth sign-in.