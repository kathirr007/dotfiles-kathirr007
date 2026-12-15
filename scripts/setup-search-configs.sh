#!/usr/bin/env bash
# Multi-Tool Search Provider Setup — launcher for Linux / macOS / Termux
# Ensures Node.js is available, then runs the standalone cross-platform setup.
# Configures the four search MCP servers across OpenCode, Claude Code/Desktop,
# Cursor, Copilot CLI/VS Code, Codex, Kiro, Antigravity, Gemini CLI, Windsurf and Cline.
# Run: ./scripts/setup-search-configs.sh [options]
# Or:  curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-search-configs.sh | bash -s -- [options]

set -euo pipefail

REPO_RAW="https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts"
JS_NAME="setup-search-configs.js"

print_step() { echo -e "\033[0;36m> $1\033[0m"; }
print_ok()   { echo -e "\033[0;32m+ $1\033[0m"; }
print_warn() { echo -e "\033[1;33m! $1\033[0m"; }
print_err()  { echo -e "\033[0;31m x $1\033[0m"; }

# Locate the JS file. When piped from curl there is no local repo dir, so fetch it.
SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || SCRIPT_DIR=""
fi
if [[ -n "$SCRIPT_DIR" && -f "$SCRIPT_DIR/$JS_NAME" ]]; then
    JS="$SCRIPT_DIR/$JS_NAME"
else
    TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/search-config-setup.XXXXXX")"
    trap 'rm -rf "$TMP_ROOT"' EXIT
    print_step "Downloading $JS_NAME..."
    curl -fsSL "$REPO_RAW/$JS_NAME" -o "$TMP_ROOT/$JS_NAME"
    JS="$TMP_ROOT/$JS_NAME"
fi

# Detect package manager (Termux uses pkg under the hood, so check it first).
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

find_node() {
    local c
    for c in node nodejs; do
        if command -v "$c" &>/dev/null; then echo "$c"; return 0; fi
    done
    return 1
}

install_node() {
    local mgr
    mgr=$(detect_pkg_mgr)
    print_step "Node.js not found. Installing via $mgr..."
    case "$mgr" in
        pkg)    pkg install -y nodejs ;;
        apt)    sudo apt update && sudo apt install -y nodejs ;;
        dnf)    sudo dnf install -y nodejs ;;
        pacman) sudo pacman -S --noconfirm nodejs ;;
        brew)   brew install node ;;
        yum)    sudo yum install -y nodejs ;;
        zypper) sudo zypper install -y nodejs ;;
        *)
            print_err "No supported package manager found."
            echo "Install Node.js 16+ manually from https://nodejs.org/ then re-run this script."
            return 1
            ;;
    esac
    # Some distros install the binary as nodejs only; make a `node` shim in ~/.local/bin.
    if command -v node &>/dev/null && ! command -v nodejs &>/dev/null; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$(command -v node)" "$HOME/.local/bin/nodejs" 2>/dev/null || true
    fi
    if command -v nodejs &>/dev/null && ! command -v node &>/dev/null; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$(command -v nodejs)" "$HOME/.local/bin/node" 2>/dev/null || true
        export PATH="$HOME/.local/bin:$PATH"
    fi
}

NODE_BIN="$(find_node || true)"
if [[ -z "$NODE_BIN" ]]; then
    install_node
    hash -r 2>/dev/null || true
    NODE_BIN="$(find_node || true)"
fi
if [[ -z "$NODE_BIN" ]]; then
    print_err "Node.js is still not available on PATH."
    echo "Install Node.js 16+ from https://nodejs.org/ and re-run this script."
    exit 1
fi

print_ok "Using $NODE_BIN ($($NODE_BIN --version))"
exec "$NODE_BIN" "$JS" "$@"
