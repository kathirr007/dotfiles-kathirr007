#!/usr/bin/env bash
# OpenCode Secondary Machine Setup (Linux/macOS)
# Sets up OpenCode configuration on a secondary machine/drive using chezmoi-managed dotfiles.

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
NC='\033[0m' # No Color

# Default values
DOTFILES_REPO="${DOTFILES_REPO:-}"
TARGET_USER="${TARGET_USER:-$USER}"
TARGET_HOME="${TARGET_HOME:-/home/$TARGET_USER}"
REPO_ROOT="${REPO_ROOT:-}"

print_header() {
    echo -e "${CYAN}=== OpenCode Secondary Machine Setup ===${NC}"
}

print_info() {
    echo -e "${GRAY}$1${NC}"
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

# Determine repo root
determine_repo_root() {
    if [[ -n "$REPO_ROOT" ]]; then
        repo_root="$REPO_ROOT"
    elif [[ -n "$DOTFILES_REPO" ]]; then
        repo_root="$DOTFILES_REPO"
    else
        # Try common locations
        local common_paths=(
            "${CHEZMOI_SOURCE_DIR:-}"
            "$HOME/.local/share/chezmoi"
            "$HOME/Library/Application Support/chezmoi"
            "$HOME/Development/dotfiles-kathirr007"
            "$HOME/dotfiles-kathirr007"
            "$HOME/Development/dotfiles"
            "$HOME/dotfiles"
            "/mnt/Development/dotfiles-kathirr007"
            "/media/$USER/Development/dotfiles-kathirr007"
        )
        for path in "${common_paths[@]}"; do
            if [[ -d "$path" && -f "$path/.chezmoirc.toml" ]]; then
                repo_root="$path"
                break
            fi
        done
    fi

    if [[ -z "${repo_root:-}" ]]; then
        print_error "Could not locate dotfiles repo. Set REPO_ROOT or DOTFILES_REPO environment variable."
        exit 1
    fi
    echo "$repo_root"
}

# Install package via package manager
install_package() {
    local pkg="$1"
    if command -v "$pkg" &>/dev/null; then
        return 0
    fi

    print_info "Installing $pkg..."
    if command -v apt &>/dev/null; then
        sudo apt update && sudo apt install -y "$pkg"
    elif command -v dnf &>/dev/null; then
        sudo dnf install -y "$pkg"
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm "$pkg"
    elif command -v brew &>/dev/null; then
        brew install "$pkg"
    elif command -v yum &>/dev/null; then
        sudo yum install -y "$pkg"
    elif command -v zypper &>/dev/null; then
        sudo zypper install -y "$pkg"
    else
        print_error "No supported package manager found. Please install $pkg manually."
        return 1
    fi
}

# Main
print_header

# Determine repo root
repo_root=$(determine_repo_root)
target_home="${TARGET_HOME}"

print_info "Dotfiles repo: $repo_root"
print_info "Target: $target_home"

# Install chezmoi if not present
install_package chezmoi

# Install age if not present
install_package age

# Verify chezmoi and age
chezmoi_version=$(chezmoi --version 2>&1)
print_success "chezmoi: $chezmoi_version"
age_version=$(age --version 2>&1)
print_success "age: $age_version"

# Check for private age key
identity_age_path="$HOME/.config/age/identity.age"
if [[ ! -f "$identity_age_path" ]]; then
    print_warning "Private age key not found at $identity_age_path"
    print_warning "Please copy identity.age from your primary machine or password manager to $identity_age_path"
    read -rp "Press Enter after copying, or Ctrl+C to cancel... " -n 1
    echo
    if [[ ! -f "$identity_age_path" ]]; then
        print_error "identity.age still not found. Exiting."
        exit 1
    fi
fi

# Initialize chezmoi
print_info "Initializing chezmoi with dotfiles repo..."
chezmoi init --source "$repo_root" --destination "$target_home" --apply=false

# Apply configuration
print_info "Applying OpenCode configuration..."
chezmoi apply --source "$repo_root" --destination "$target_home" -v

# Verify
print_info "Verifying applied configuration..."
all_good=true

if [[ -f "$target_home/.config/opencode/opencode.json" ]]; then
    print_success "opencode.json applied"
    content=$(cat "$target_home/.config/opencode/opencode.json")
    [[ "$content" == *"tinyfish-api-key"* ]] && print_success "  TinyFish API key reference present"
    [[ "$content" == *"exa-api-key"* ]] && print_success "  Exa API key reference present"
else
    print_error "opencode.json NOT found"
    all_good=false
fi

[[ -f "$target_home/.config/opencode/AGENTS.md" ]] && print_success "AGENTS.md applied" || { print_error "AGENTS.md NOT found"; all_good=false; }

if [[ -d "$target_home/.config/opencode/secrets" ]]; then
    print_success "secrets directory present"
    [[ -f "$target_home/.config/opencode/secrets/exa-api-key" ]] && print_success "  Exa API key file present"
    [[ -f "$target_home/.config/opencode/secrets/tinyfish-api-key" ]] && print_success "  TinyFish API key file present"
else
    print_error "secrets directory NOT found"
    all_good=false
fi

# Check skills
skills_dir="$target_home/.agents/skills"
if [[ -d "$skills_dir" ]]; then
    skill_count=$(find "$skills_dir" -mindepth 1 -maxdepth 1 -type d | wc -l)
    print_success "Skills directory present ($skill_count skills)"
else
    print_error "Skills directory NOT found"
    all_good=false
fi

echo
echo -e "${CYAN}=== Setup Complete ===${NC}"
if [[ "$all_good" == true ]]; then
    print_success "All components verified successfully!"
else
    print_warning "Some components missing - check output above"
fi

echo
echo -e "${YELLOW}Next steps:${NC}"
echo "1. Restart OpenCode if running"
echo "2. Run 'opencode mcp list' to verify MCP servers"
echo "3. For Tavily MCP: run '/mcps' in OpenCode and sign in"
echo "4. For TinyFish MCP: run 'opencode mcp auth tinyfish' if needed"