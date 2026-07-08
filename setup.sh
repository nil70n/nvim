#!/usr/bin/env bash
# Bootstrap Neovim and all dependencies on a fresh Ubuntu installation.
# Run from anywhere — the script detects its own location as the config source.

set -euo pipefail

# ── Colours ──────────────────────────────────────────────────────────────────
GREEN='\033[0;32m'; BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()     { echo -e "\n${BLUE}==>${NC} $*"; }
success() { echo -e "  ${GREEN}✓${NC} $*"; }
warn()    { echo -e "  ${YELLOW}!${NC} $*"; }
die()     { echo -e "  ${RED}✗${NC} $*" >&2; exit 1; }

[[ "$OSTYPE" == linux* ]] || die "This script targets Linux (Ubuntu)."

ARCH=$(dpkg --print-architecture 2>/dev/null) || die "Could not detect dpkg architecture."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── 1. System packages ────────────────────────────────────────────────────────
log "Installing system packages..."
sudo apt-get update -qq
sudo apt-get install -y \
  git curl wget unzip tar \
  build-essential cmake \
  ripgrep fd-find \
  xclip \
  python3 python3-pip
success "System packages ready"

# fd-find ships the binary as 'fdfind' on Ubuntu; expose it as 'fd'
if ! command -v fd &>/dev/null; then
  sudo ln -sf "$(command -v fdfind)" /usr/local/bin/fd
  success "Created fd → fdfind symlink"
fi

# Ensure ~/.local/bin is in PATH for pip-installed tools
export PATH="$HOME/.local/bin:$PATH"

# ── 2. Neovim (latest stable) ─────────────────────────────────────────────────
log "Installing Neovim..."
NVIM_TAG=$(curl -s https://api.github.com/repos/neovim/neovim/releases/latest \
  | grep '"tag_name"' | cut -d'"' -f4)

if [[ "$ARCH" == "arm64" ]]; then
  NVIM_ASSET="nvim-linux-arm64.tar.gz"
else
  NVIM_ASSET="nvim-linux-x86_64.tar.gz"
fi
NVIM_DIR="${NVIM_ASSET%.tar.gz}"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

curl -fsSL "https://github.com/neovim/neovim/releases/download/${NVIM_TAG}/${NVIM_ASSET}" \
  -o "$TMP/$NVIM_ASSET"
sudo rm -rf "/opt/$NVIM_DIR"
sudo tar -C /opt -xzf "$TMP/$NVIM_ASSET"
sudo ln -sf "/opt/$NVIM_DIR/bin/nvim" /usr/local/bin/nvim
success "Neovim $("$(command -v nvim)" --version | head -1) installed"

# ── 3. Node.js via nvm ───────────────────────────────────────────────────────
log "Installing Node.js via nvm..."
export NVM_DIR="$HOME/.nvm"
if [[ ! -d "$NVM_DIR" ]]; then
  NVM_TAG=$(curl -s https://api.github.com/repos/nvm-sh/nvm/releases/latest \
    | grep '"tag_name"' | cut -d'"' -f4)
  curl -o- "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_TAG}/install.sh" | bash
fi
# shellcheck source=/dev/null
source "$NVM_DIR/nvm.sh"
nvm install --lts
nvm use --lts
nvm alias default 'lts/*'
success "Node $(node --version) / npm $(npm --version)"

# Ensure nvm's node is on PATH for subsequent commands in this script
export PATH="$(dirname "$(command -v node)"):$PATH"

# ── 4. Global npm packages ────────────────────────────────────────────────────
log "Installing global npm packages..."
npm install -g prettier
success "prettier $(prettier --version)"

# ── 5. Python packages ────────────────────────────────────────────────────────
log "Installing Python packages..."
pip3 install --user xmlformatter
success "xmlformatter installed"

# ── 6. StyLua ─────────────────────────────────────────────────────────────────
log "Installing StyLua..."
STYLUA_TAG=$(curl -s https://api.github.com/repos/JohnnyMorganz/StyLua/releases/latest \
  | grep '"tag_name"' | cut -d'"' -f4)
if [[ "$ARCH" == "arm64" ]]; then
  STYLUA_ASSET="stylua-linux-aarch64.zip"
else
  STYLUA_ASSET="stylua-linux-x86_64.zip"
fi
curl -fsSL "https://github.com/JohnnyMorganz/StyLua/releases/download/${STYLUA_TAG}/${STYLUA_ASSET}" \
  -o "$TMP/stylua.zip"
unzip -q "$TMP/stylua.zip" -d "$TMP/stylua"
sudo install -m 755 "$TMP/stylua/stylua" /usr/local/bin/stylua
success "$(stylua --version)"

# ── 7. Neovim config ──────────────────────────────────────────────────────────
log "Setting up Neovim config..."
NVIM_CONFIG="$HOME/.config/nvim"
if [[ "$SCRIPT_DIR" != "$NVIM_CONFIG" ]]; then
  if [[ -e "$NVIM_CONFIG" ]]; then
    warn "~/.config/nvim already exists — skipping; move/remove it if you want to link this config"
  else
    mkdir -p "$HOME/.config"
    ln -s "$SCRIPT_DIR" "$NVIM_CONFIG"
    success "Config linked: $SCRIPT_DIR → $NVIM_CONFIG"
  fi
else
  success "Config already at ~/.config/nvim"
fi

# ── 8. Install plugins (headless) ─────────────────────────────────────────────
log "Installing Neovim plugins (this may take a while)..."
nvim --headless '+Lazy! sync' +qa
success "Plugins installed"

# ── 9. Build telescope-fzf-native ─────────────────────────────────────────────
log "Building telescope-fzf-native..."
FZF_NATIVE="$HOME/.local/share/nvim/lazy/telescope-fzf-native.nvim"
if [[ -d "$FZF_NATIVE" ]]; then
  make -C "$FZF_NATIVE" --quiet
  success "telescope-fzf-native built"
else
  warn "telescope-fzf-native directory not found — run ':Lazy sync' inside Neovim"
fi

# ── Done ──────────────────────────────────────────────────────────────────────
echo -e "\n${GREEN}Setup complete!${NC}"
echo "  • Launch Neovim: nvim"
echo "  • LSP servers (gopls, tsserver, eslint, …) will be auto-installed by Mason on first open."
echo "  • For C# / OmniSharp support, install the .NET SDK: https://dot.net"
echo "  • For Go development, install Go: https://go.dev/dl"
echo "  • nvm was added to your shell — run 'source ~/.bashrc' (or open a new terminal)."
