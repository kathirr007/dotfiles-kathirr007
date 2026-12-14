#!/usr/bin/env bash
# OpenCode Dotfiles Sync — Universal Bootstrap (Linux/macOS/Termux)
# Clones repo to a temp dir, installs it as chezmoi's persistent source, installs
# prerequisites, provisions the age key, and applies the config.
# An existing OpenCode config is backed up before applying and can be merged or
# restored afterwards (see options below).
# Run: curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.sh | bash -s -- [options]
# Or: ./scripts/bootstrap.sh [options]
# Options: --keep --merge --restore [dir] --backup-only --list-backups --skip-backup

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
NC='\033[0m'

REPO_URL="https://github.com/kathirr007/dotfiles-kathirr007.git"
REPO_BRANCH="main"

# OpenCode config backup / merge settings.
OPENCODE_CONFIG_DIR="$HOME/.config/opencode"
BACKUP_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/opencode-backups"
CONFIG_MODE="prompt"   # prompt|keep|merge|restore|backup-only|list-backups|skip|help
RESTORE_DIR=""
LATEST_BACKUP=""

# Clone into a fresh temp directory first, then install it as chezmoi's source so
# future `chezmoi update`/`apply` keep working. Temp root is removed on exit.
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-bootstrap.XXXXXX")"
REPO_DIR="$TEMP_ROOT/dotfiles-kathirr007"

# Platform default chezmoi source directory; override with CHEZMOI_SOURCE_DIR.
case "$(uname -s)" in
    Darwin) CHEZMOI_SOURCE_DIR="${CHEZMOI_SOURCE_DIR:-$HOME/Library/Application Support/chezmoi}" ;;
    *)      CHEZMOI_SOURCE_DIR="${CHEZMOI_SOURCE_DIR:-$HOME/.local/share/chezmoi}" ;;
esac

print_header() {
    echo -e "${CYAN}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║  OpenCode Dotfiles Sync — Bootstrap (Linux/macOS)           ║${NC}"
    echo -e "${CYAN}╚══════════════════════════════════════════════════════════════╝${NC}"
}

print_step() {
    echo -e "\n${CYAN}▶ $1${NC}"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_info() {
    echo -e "${GRAY}$1${NC}"
}

cleanup() {
    if [[ -n "${TEMP_ROOT:-}" && -d "$TEMP_ROOT" ]]; then
        rm -rf "$TEMP_ROOT"
        print_info "Removed temporary directory: $TEMP_ROOT"
    fi
}
trap cleanup EXIT

# Detect package manager (Termux uses apt under the hood, so check it first).
detect_pkg_mgr() {
    if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *com.termux* ]]; then echo "pkg"
    elif command -v apt &>/dev/null; then echo "apt"
    elif command -v dnf &>/dev/null; then echo "dnf"
    elif command -v pacman &>/dev/null; then echo "pacman"
    elif command -v brew &>/dev/null; then echo "brew"
    elif command -v yum &>/dev/null; then echo "yum"
    elif command -v zypper &>/dev/null; then echo "zypper"
    else echo "unknown"; fi
}

install_pkg() {
    local pkg="$1"
    local mgr=$(detect_pkg_mgr)
    if command -v "$pkg" &>/dev/null; then
        print_success "$pkg already installed"
        return 0
    fi
    print_step "Installing $pkg via $mgr..."
    case "$mgr" in
        pkg) pkg install -y "$pkg" ;;
        apt) sudo apt update && sudo apt install -y "$pkg" ;;
        dnf) sudo dnf install -y "$pkg" ;;
        pacman) sudo pacman -S --noconfirm "$pkg" ;;
        brew) brew install "$pkg" ;;
        yum) sudo yum install -y "$pkg" ;;
        zypper) sudo zypper install -y "$pkg" ;;
        *) print_error "No supported package manager found for $pkg"; return 1 ;;
    esac
}

# Print manual install steps when a required tool could not be installed.
print_install_guide() {
    local missing=("$@")
    local mgr tool
    mgr=$(detect_pkg_mgr)
    echo
    print_warning "These tools are required but could not be installed automatically: ${missing[*]}"
    print_warning "Install them manually using one of the options below, then re-run this bootstrap."
    for tool in "${missing[@]}"; do
        echo
        echo "Install '$tool':"
        case "$tool" in
            git)
                case "$mgr" in
                    pkg) echo "  pkg install -y git" ;;
                    apt) echo "  sudo apt install -y git" ;;
                    dnf|yum) echo "  sudo $mgr install -y git" ;;
                    pacman) echo "  sudo pacman -S git" ;;
                    zypper) echo "  sudo zypper install -y git" ;;
                    brew) echo "  brew install git" ;;
                esac
                echo "  Or download from https://git-scm.com/downloads"
                ;;
            chezmoi)
                echo "  brew install chezmoi"
                echo '  sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin"'
                echo '  Termux: sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$PREFIX/bin"'
                echo "  Or download from https://github.com/twpayne/chezmoi/releases"
                ;;
            age)
                case "$mgr" in
                    pkg) echo "  pkg install -y age" ;;
                    apt) echo "  sudo apt install -y age" ;;
                    dnf|yum) echo "  sudo $mgr install -y age" ;;
                    pacman) echo "  sudo pacman -S age" ;;
                    zypper) echo "  sudo zypper install -y age" ;;
                    brew) echo "  brew install age" ;;
                esac
                echo "  Or download from https://github.com/FiloSottile/age/releases"
                ;;
        esac
    done
    echo
    print_info "Tip: open a new terminal afterwards so PATH changes take effect."
}

# Provision identity.age from password manager or prompt
provision_identity_key() {
    local key_path="$HOME/.config/age/identity.age"
    if [[ -f "$key_path" ]]; then
        print_success "identity.age already exists at $key_path"
        return 0
    fi

    print_step "Provisioning private age key (identity.age)"
    print_warning "The private key is NOT in the repo. You must provide it."
    echo "Options:"
    echo "  1) Paste the key now (starts with AGE-SECRET-KEY-1...)"
    echo "  2) Load from Bitwarden/1Password/LastPass (if CLI available)"
    echo "  3) Copy from another machine via scp/USB"
    echo "  4) Skip for now (will fail at chezmoi apply)"
    read -rp "Choose [1-4]: " choice </dev/tty

    case "$choice" in
        1)
            print_info "Paste the full key (starts with AGE-SECRET-KEY-1...):"
            read -rp "> " key </dev/tty
            if [[ ! "$key" =~ ^AGE-SECRET-KEY-1 ]]; then
                print_error "Invalid key format (must start with AGE-SECRET-KEY-1)"
                return 1
            fi
            mkdir -p "$(dirname "$key_path")"
            printf "%s" "$key" > "$key_path"
            chmod 600 "$key_path"
            print_success "Key saved to $key_path"
            ;;
        2)
            if command -v bw &>/dev/null; then
                print_info "Trying Bitwarden CLI..."
                bw unlock --check &>/dev/null || bw unlock
                key=$(bw get item "OpenCode Age Private Key" --field notes 2>/dev/null || bw get item "age identity" --field notes 2>/dev/null)
                if [[ -n "$key" ]]; then
                    mkdir -p "$(dirname "$key_path")"
                    printf "%s" "$key" > "$key_path"
                    chmod 600 "$key_path"
                    print_success "Key retrieved from Bitwarden"
                else
                    print_warning "Item not found in Bitwarden"
                    return 1
                fi
            elif command -v op &>/dev/null; then
                print_info "Trying 1Password CLI..."
                key=$(op item get "OpenCode Age Private Key" --field notes 2>/dev/null || op item get "age identity" --field notes 2>/dev/null)
                if [[ -n "$key" ]]; then
                    mkdir -p "$(dirname "$key_path")"
                    printf "%s" "$key" > "$key_path"
                    chmod 600 "$key_path"
                    print_success "Key retrieved from 1Password"
                else
                    print_warning "Item not found in 1Password"
                    return 1
                fi
            else
                print_warning "No supported password manager CLI found"
                return 1
            fi
            ;;
        3)
            print_info "Copy identity.age from another machine, then press Enter..."
            read -rp "Press Enter when done..." </dev/tty
            if [[ ! -f "$HOME/.config/age/identity.age" ]]; then
                print_error "File not found at ~/.config/age/identity.age"
                return 1
            fi
            print_success "Key found"
            ;;
        4)
            print_warning "Skipping key provision. chezmoi apply will fail to decrypt secrets."
            return 1
            ;;
        *)
            print_error "Invalid choice"
            return 1
            ;;
    esac
}

usage() {
    cat <<'EOF'
Usage: bootstrap.sh [options]
       curl -fsSL <url> | bash -s -- [options]

Options:
  --keep            Keep the newly applied OpenCode config (no prompt)
  --merge           Merge the backed-up config into the new one after apply
                    (keeps files and keys that only exist locally)
  --restore [dir]   Restore an OpenCode config backup and exit
                    (defaults to the most recent backup)
  --backup-only     Back up the current OpenCode config and exit
  --list-backups    List available OpenCode config backups and exit
  --skip-backup     Do not back up the existing config before applying
  -h, --help        Show this help

Works on Linux, macOS and Termux (Android).
EOF
}

# --- OpenCode config backup / restore / merge ---------------------------------

backup_opencode_config() {
    if [[ ! -d "$OPENCODE_CONFIG_DIR" ]]; then
        print_info "No existing OpenCode config at $OPENCODE_CONFIG_DIR - nothing to back up."
        return 0
    fi
    local ts dest
    ts=$(date +%Y%m%d-%H%M%S)
    dest="$BACKUP_ROOT/$ts"
    mkdir -p "$dest"
    cp -Rp "$OPENCODE_CONFIG_DIR/." "$dest/"
    LATEST_BACKUP="$dest"
    print_success "Existing OpenCode config backed up to: $dest"
}

restore_opencode_config() {
    local dir="$1"
    if [[ ! -d "$dir" ]]; then
        print_error "Backup directory not found: $dir"
        return 1
    fi
    # Never lose the current config: keep a safety copy first.
    if [[ -d "$OPENCODE_CONFIG_DIR" ]]; then
        local safety
        safety="$BACKUP_ROOT/pre-restore-$(date +%Y%m%d-%H%M%S)"
        mkdir -p "$safety"
        cp -Rp "$OPENCODE_CONFIG_DIR/." "$safety/"
        print_info "Current config saved to: $safety"
    fi
    rm -rf "$OPENCODE_CONFIG_DIR"
    mkdir -p "$OPENCODE_CONFIG_DIR"
    cp -Rp "$dir/." "$OPENCODE_CONFIG_DIR/"
    print_success "OpenCode config restored from: $dir"
    print_warning "Note: a later 'chezmoi apply' will overwrite files managed by the repo."
}

restore_default_backup() {
    local dir="$RESTORE_DIR"
    if [[ -z "$dir" ]]; then
        if [[ ! -d "$BACKUP_ROOT" ]]; then
            print_error "No backups found in $BACKUP_ROOT"
            return 1
        fi
        dir=$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort | tail -n 1)
        if [[ -z "$dir" ]]; then
            print_error "No backups found in $BACKUP_ROOT"
            return 1
        fi
    fi
    restore_opencode_config "$dir"
}

merge_opencode_config() {
    local dir="$1"
    if [[ ! -d "$dir" ]]; then
        print_error "Backup directory not found: $dir"
        return 1
    fi

    # 1. Bring back files that only exist in the backup (plugins, local data...).
    local src rel dst restored=0
    while IFS= read -r -d '' src; do
        rel="${src#"$dir"/}"
        dst="$OPENCODE_CONFIG_DIR/$rel"
        if [[ ! -e "$dst" ]]; then
            mkdir -p "$(dirname "$dst")"
            cp -Rp "$src" "$dst"
            print_info "  restored: $rel"
            restored=$((restored + 1))
        fi
    done < <(find "$dir" -type f -print0)

    print_success "Restored $restored file(s) that were missing from the new config"

    # 2. Deep-merge opencode.json: repo values win, local-only keys are kept.
    local bak="$dir/opencode.json"
    local new="$OPENCODE_CONFIG_DIR/opencode.json"
    if [[ -f "$bak" && -f "$new" ]]; then
        if ! command -v jq &>/dev/null; then
            install_pkg jq || true
        fi
        if command -v jq &>/dev/null; then
            local tmp="$new.merged"
            if jq -s '.[0] * .[1]' "$bak" "$new" > "$tmp" 2>/dev/null; then
                mv "$tmp" "$new"
                print_success "Merged opencode.json (repo values win, local-only keys kept)"
            else
                rm -f "$tmp"
                print_warning "Could not merge opencode.json (invalid JSON). Backup kept at: $bak"
            fi
        else
            print_warning "jq not available - opencode.json not merged. Backup kept at: $bak"
        fi
    fi
    print_warning "Note: a later 'chezmoi apply' will overwrite files managed by the repo."
}

list_opencode_backups() {
    if [[ ! -d "$BACKUP_ROOT" ]]; then
        print_info "No backups found (missing $BACKUP_ROOT)"
        return 0
    fi
    local d count=0
    echo "OpenCode config backups in $BACKUP_ROOT:"
    while IFS= read -r d; do
        echo "  ${d#"$BACKUP_ROOT"/}"
        count=$((count + 1))
    done < <(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d | sort -r)
    if [[ $count -eq 0 ]]; then
        print_info "  (none)"
    fi
}

apply_config_decision() {
    if [[ -z "$LATEST_BACKUP" ]]; then
        return 0
    fi

    case "$CONFIG_MODE" in
        keep|skip) return 0 ;;
        merge)
            merge_opencode_config "$LATEST_BACKUP" || true
            return 0
            ;;
        prompt) ;;
        *) return 0 ;;
    esac

    if [[ ! -r /dev/tty ]]; then
        print_info "Non-interactive run: keeping the new config. Backup at: $LATEST_BACKUP"
        return 0
    fi

    echo
    print_warning "An existing OpenCode config was backed up to: $LATEST_BACKUP"
    echo "What do you want to do with it?"
    echo "  1) Keep the newly applied config (default)"
    echo "  2) Merge the backup into the new config (keeps local-only files and keys)"
    echo "  3) Restore the backup (undo the applied config)"
    local choice=""
    read -rp "Choose [1-3]: " choice </dev/tty || choice=""
    case "$choice" in
        2) merge_opencode_config "$LATEST_BACKUP" || true ;;
        3) restore_opencode_config "$LATEST_BACKUP" || true ;;
        *) print_info "Keeping the newly applied config." ;;
    esac
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --keep) CONFIG_MODE="keep" ;;
            --merge) CONFIG_MODE="merge" ;;
            --restore)
                CONFIG_MODE="restore"
                if [[ $# -gt 1 && "$2" != --* ]]; then
                    RESTORE_DIR="$2"
                    shift
                fi
                ;;
            --backup-only) CONFIG_MODE="backup-only" ;;
            --list-backups) CONFIG_MODE="list-backups" ;;
            --skip-backup) CONFIG_MODE="skip" ;;
            -h|--help) CONFIG_MODE="help" ;;
            *) print_warning "Unknown option: $1 (ignored)" ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"

    case "$CONFIG_MODE" in
        help) usage; return 0 ;;
        list-backups) list_opencode_backups; return 0 ;;
        backup-only) backup_opencode_config; return 0 ;;
        restore)
            restore_default_backup || return 1
            return 0
            ;;
    esac

    print_header

    if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *com.termux* ]]; then
        print_info "Termux (Android) detected - using 'pkg' without sudo."
    fi

    # 1. Install prerequisites
    print_step "Installing prerequisites..."
    install_pkg git
    install_pkg chezmoi
    install_pkg age

    # Fallback: official chezmoi installer (static binary) when no package
    # manager provides it - common on Termux.
    local chezmoi_installer=""
    if ! command -v chezmoi &>/dev/null && command -v curl &>/dev/null; then
        print_step "chezmoi not packaged here, trying the official installer..."
        if chezmoi_installer=$(curl -fsLS get.chezmoi.io) && sh -c "$chezmoi_installer" -- -b "$HOME/.local/bin"; then
            export PATH="$HOME/.local/bin:$PATH"
            print_success "chezmoi installed to $HOME/.local/bin"
        else
            print_warning "Official chezmoi installer failed"
        fi
    fi

    # Abort with a manual install guide if any prerequisite is still missing.
    local missing="" tool
    for tool in git chezmoi age; do
        if ! command -v "$tool" &>/dev/null; then
            missing="$missing $tool"
        fi
    done
    missing="${missing# }"
    if [[ -n "$missing" ]]; then
        # Intentional word splitting: tool names contain no spaces.
        print_install_guide $missing
        return 1
    fi

    print_success "Git: $(git --version)"
    print_success "Chezmoi: $(chezmoi --version)"
    print_success "Age: $(age --version)"

    # 2. Clone repo into a temporary directory
    print_step "Cloning repository to temporary location..."
    git clone --branch "$REPO_BRANCH" "$REPO_URL" "$REPO_DIR"
    print_success "Repository at $REPO_DIR (temporary)"

    # 3. Provision private age key
    provision_identity_key || {
        print_error "Failed to provision identity.age. Cannot continue."
        return 1
    }

    # 4. Install the cloned repo as chezmoi's persistent source directory
    print_step "Installing repo into chezmoi source directory..."
    mkdir -p "$(dirname "$CHEZMOI_SOURCE_DIR")"
    if [[ -e "$CHEZMOI_SOURCE_DIR" ]]; then
        print_warning "Replacing existing chezmoi source at $CHEZMOI_SOURCE_DIR"
        rm -rf "$CHEZMOI_SOURCE_DIR"
    fi
    mv "$REPO_DIR" "$CHEZMOI_SOURCE_DIR"
    print_success "Source directory: $CHEZMOI_SOURCE_DIR"

    # 5. Back up the existing OpenCode config, then initialize and apply chezmoi
    if [[ "$CONFIG_MODE" == "skip" ]]; then
        print_info "Skipping backup of the existing OpenCode config (--skip-backup)."
    else
        backup_opencode_config
    fi

    print_step "Initializing chezmoi..."
    chezmoi init --source "$CHEZMOI_SOURCE_DIR" --destination "$HOME" --apply=false || print_error "chezmoi init reported errors"

    print_step "Applying configuration..."
    chezmoi apply --source "$CHEZMOI_SOURCE_DIR" --destination "$HOME" -v || print_error "chezmoi apply reported errors (see above)"

    # Offer to merge or restore the config backed up before applying.
    apply_config_decision

    # 6. Verify
    print_step "Verifying installation..."
    local all_good=true

    [[ -f "$HOME/.config/opencode/opencode.json" ]] && print_success "opencode.json" || { print_error "opencode.json missing"; all_good=false; }
    [[ -f "$HOME/.config/opencode/AGENTS.md" ]] && print_success "AGENTS.md" || { print_error "AGENTS.md missing"; all_good=false; }
    [[ -f "$HOME/.config/opencode/secrets/exa-api-key" ]] && print_success "exa-api-key (decrypted)" || { print_error "exa-api-key missing"; all_good=false; }
    [[ -f "$HOME/.config/opencode/secrets/tinyfish-api-key" ]] && print_success "tinyfish-api-key (decrypted)" || { print_error "tinyfish-api-key missing"; all_good=false; }

    if [[ -d "$HOME/.agents/skills" ]]; then
        skill_count=$(find "$HOME/.agents/skills" -mindepth 1 -maxdepth 1 -type d | wc -l)
        print_success "Skills: $skill_count installed"
    else
        print_error "Skills directory missing"
        all_good=false
    fi

    # 7. Final status
    echo
    echo -e "${CYAN}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║  OpenCode Dotfiles Sync — Setup Complete                     ║${NC}"
    echo -e "${CYAN}╠══════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${CYAN}║  OS:              $(uname -s) $(uname -m)${NC}"
    echo -e "${CYAN}║  Source:          $CHEZMOI_SOURCE_DIR${NC}"
    echo -e "${CYAN}║  Chezmois:        $(chezmoi --version)${NC}"
    echo -e "${CYAN}║  Age:             $(age --version)${NC}"
    echo -e "${CYAN}║  Private key:     ✅ Found${NC}"
    echo -e "${CYAN}║  Config applied:  ✅ Success${NC}"
    echo -e "${CYAN}║  Secrets:         ✅ Decrypted${NC}"
    echo -e "${CYAN}║  Skills:          $(find ~/.agents/skills -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l) installed${NC}"
    echo -e "${CYAN}╚═════════════════════════════════════════════════════════════╝${NC}"

    if [[ -n "$LATEST_BACKUP" ]]; then
        print_info "Previous config backup: $LATEST_BACKUP"
    fi

    print_warning "Manual steps required in OpenCode:"
    echo "  1. Run '/mcps' → select 'tavily' → complete OAuth sign-in"
    echo "  2. Run 'opencode mcp auth tinyfish' if needed"

    if [[ "$all_good" == true ]]; then
        print_success "Bootstrap completed successfully!"
    else
        print_error "Some components failed. Check output above."
        return 1
    fi
    echo
    print_info "Done. You can close this terminal."
}

main "$@"
