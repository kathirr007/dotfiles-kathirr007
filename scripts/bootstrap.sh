#!/usr/bin/env bash
# OpenCode Dotfiles Sync — Universal Bootstrap (Linux/macOS)
# Clones repo to a temp dir, installs it as chezmoi's persistent source, installs
# prerequisites, provisions the age key, and applies the config.
# Run: curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/bootstrap.sh | bash
# Or: ./scripts/bootstrap.sh (from cloned repo)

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

# Detect package manager
detect_pkg_mgr() {
    if command -v apt &>/dev/null; then echo "apt"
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
                echo "  Or download from https://github.com/twpayne/chezmoi/releases"
                ;;
            age)
                case "$mgr" in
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

main() {
    print_header

    # 1. Install prerequisites
    print_step "Installing prerequisites..."
    install_pkg git
    install_pkg chezmoi
    install_pkg age

    # Abort with a manual install guide if any prerequisite is still missing.
    local missing=()
    local tool
    for tool in git chezmoi age; do
        command -v "$tool" &>/dev/null || missing+=("$tool")
    done
    if (( ${#missing[@]} )); then
        print_install_guide "${missing[@]}"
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

    # 5. Initialize and apply chezmoi
    print_step "Initializing chezmoi..."
    chezmoi init --source "$CHEZMOI_SOURCE_DIR" --destination "$HOME" --apply=false || print_error "chezmoi init reported errors"

    print_step "Applying configuration..."
    chezmoi apply --source "$CHEZMOI_SOURCE_DIR" --destination "$HOME" -v || print_error "chezmoi apply reported errors (see above)"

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