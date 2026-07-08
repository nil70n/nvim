#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# WSL Automated Setup
#
# Configures a fresh WSL / Ubuntu environment to match the author's setup:
# installs dotnet, golang and node (plus the Neovim toolchain), configures git,
# picks a terminal multiplexer, installs this Neovim config and optionally the
# Obsidian integration.
#
# Install with:
#   bash <(curl -fsSL https://raw.githubusercontent.com/nil70n/nvim/main/install.sh)
#
# or, from a checkout:
#   ./install.sh
# ─────────────────────────────────────────────────────────────────────────────

set -euo pipefail

# ── Config ───────────────────────────────────────────────────────────────────
REPO_URL="${REPO_URL:-https://github.com/nil70n/nvim.git}"
REPO_BRANCH="${REPO_BRANCH:-main}"
NVIM_CONFIG="$HOME/.config/nvim"
OBSIDIAN_MARKER="$NVIM_CONFIG/.obsidian.disabled"

# ── Colours / logging ────────────────────────────────────────────────────────
GREEN='\033[0;32m'; BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()     { echo -e "\n${BLUE}==>${NC} $*"; }
success() { echo -e "  ${GREEN}✓${NC} $*"; }
warn()    { echo -e "  ${YELLOW}!${NC} $*"; }
die()     { echo -e "  ${RED}✗${NC} $*" >&2; exit 1; }

# ── Interactive helpers (always read from the real terminal) ──────────────────
# When the script is run via `bash <(curl ...)`, stdin is the script itself,
# so every prompt must talk to /dev/tty directly.
have_tty() { [[ -e /dev/tty ]] && { : >/dev/tty; } 2>/dev/null; }

ask() { # ask "Question" "default" -> echoes answer
  local prompt="$1" default="${2:-}" reply
  if ! have_tty; then echo "$default"; return; fi
  if [[ -n "$default" ]]; then
    printf '%b' "  ${YELLOW}?${NC} $prompt [$default]: " >/dev/tty
  else
    printf '%b' "  ${YELLOW}?${NC} $prompt: " >/dev/tty
  fi
  read -r reply </dev/tty || reply=""
  echo "${reply:-$default}"
}

confirm() { # confirm "Question" "Y|N" -> returns 0 for yes
  local prompt="$1" default="${2:-Y}" reply
  if ! have_tty; then [[ "$default" == "Y" ]]; return; fi
  local hint="[Y/n]"; [[ "$default" == "N" ]] && hint="[y/N]"
  printf '%b' "  ${YELLOW}?${NC} $prompt $hint: " >/dev/tty
  read -r reply </dev/tty || reply=""
  reply="${reply:-$default}"
  [[ "$reply" =~ ^[Yy] ]]
}

choose() { # choose "Question" opt1 opt2 ... -> echoes chosen option
  local prompt="$1"; shift
  local -a opts=("$@") reply idx
  if ! have_tty; then echo "${opts[0]}"; return; fi
  printf '%b\n' "  ${YELLOW}?${NC} $prompt" >/dev/tty
  local i=1
  for o in "${opts[@]}"; do printf '      %d) %s\n' "$i" "$o" >/dev/tty; ((i++)); done
  printf '%b' "      choice [1]: " >/dev/tty
  read -r reply </dev/tty || reply=""
  reply="${reply:-1}"
  if [[ "$reply" =~ ^[0-9]+$ ]] && (( reply >= 1 && reply <= ${#opts[@]} )); then
    idx=$((reply - 1)); echo "${opts[$idx]}"
  else
    echo "${opts[0]}"
  fi
}

# ── Environment detection ────────────────────────────────────────────────────
[[ "$OSTYPE" == linux* ]] || die "This script targets Linux (Ubuntu on WSL)."
command -v apt-get >/dev/null || die "apt-get not found — this script targets Debian/Ubuntu."
ARCH=$(dpkg --print-architecture 2>/dev/null) || die "Could not detect dpkg architecture."

if grep -qiE 'microsoft|wsl' /proc/version 2>/dev/null; then
  success "Detected WSL environment"
else
  warn "This does not look like WSL — continuing anyway (native Ubuntu is fine)."
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# ── 0. Resolve the repository (clone if we were piped from curl) ──────────────
resolve_repo() {
  local src=""
  if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  fi
  if [[ -n "$src" && -f "$src/init.lua" && -d "$src/lua" ]]; then
    REPO_DIR="$src"
    success "Using local checkout: $REPO_DIR"
    return
  fi
  if [[ -f "$NVIM_CONFIG/init.lua" && -d "$NVIM_CONFIG/.git" ]]; then
    REPO_DIR="$NVIM_CONFIG"
    success "Using existing config repo: $REPO_DIR"
    return
  fi
  log "Cloning $REPO_URL ..."
  command -v git >/dev/null || { sudo apt-get update -qq && sudo apt-get install -y git; }
  git clone --depth 1 --branch "$REPO_BRANCH" "$REPO_URL" "$TMP/nvim-config"
  REPO_DIR="$TMP/nvim-config"
  success "Cloned to $REPO_DIR"
}

# ── 1. System packages ───────────────────────────────────────────────────────
install_system_packages() {
  log "Installing system packages..."
  sudo apt-get update -qq
  sudo apt-get install -y \
    git curl wget unzip tar ca-certificates \
    build-essential cmake \
    ripgrep fd-find \
    xclip \
    python3 python3-pip
  success "System packages ready"
  if ! command -v fd &>/dev/null && command -v fdfind &>/dev/null; then
    sudo ln -sf "$(command -v fdfind)" /usr/local/bin/fd
    success "Created fd → fdfind symlink"
  fi
}

# ── 2. Go (golang) ───────────────────────────────────────────────────────────
install_go() {
  log "Installing Go..."
  if command -v go &>/dev/null; then
    success "Go already installed: $(go version)"
    return
  fi
  local goarch="amd64"; [[ "$ARCH" == "arm64" ]] && goarch="arm64"
  local ver
  ver=$(curl -fsSL "https://go.dev/VERSION?m=text" | head -1) || die "Could not resolve latest Go version"
  local tarball="${ver}.linux-${goarch}.tar.gz"
  curl -fsSL "https://go.dev/dl/${tarball}" -o "$TMP/$tarball"
  sudo rm -rf /usr/local/go
  sudo tar -C /usr/local -xzf "$TMP/$tarball"
  export PATH="/usr/local/go/bin:$PATH"
  # shellcheck disable=SC2016  # intentional: literal line, expands at shell startup
  add_path_line 'export PATH="$PATH:/usr/local/go/bin:$HOME/go/bin"'
  success "$(/usr/local/go/bin/go version)"
}

# ── 3. .NET SDK (dotnet) ─────────────────────────────────────────────────────
install_dotnet() {
  log "Installing .NET SDK..."
  if command -v dotnet &>/dev/null; then
    success "dotnet already installed: $(dotnet --version)"
    return
  fi
  # Ubuntu 24.04 ships the .NET SDK in the main repositories.
  local pkg="dotnet-sdk-10.0"
  if ! apt-cache show "$pkg" &>/dev/null; then
    warn "$pkg not in apt cache — falling back to dotnet-sdk-8.0"
    pkg="dotnet-sdk-8.0"
  fi
  sudo apt-get install -y "$pkg"
  success "dotnet $(dotnet --version) installed"
}

# ── 4. Node.js via nvm ───────────────────────────────────────────────────────
install_node() {
  log "Installing Node.js via nvm..."
  export NVM_DIR="$HOME/.nvm"
  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    local nvm_tag
    nvm_tag=$(curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest \
      | grep '"tag_name"' | cut -d'"' -f4)
    curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${nvm_tag}/install.sh" | bash
  fi
  # shellcheck source=/dev/null
  source "$NVM_DIR/nvm.sh"
  nvm install --lts
  nvm use --lts
  nvm alias default 'lts/*'
  local node_bin; node_bin="$(dirname "$(command -v node)")"
  export PATH="$node_bin:$PATH"
  success "Node $(node --version) / npm $(npm --version)"
}

# ── 5. Neovim toolchain (prettier, xmlformatter, stylua) ─────────────────────
install_nvim_tooling() {
  log "Installing formatter toolchain..."
  if npm install -g prettier >/dev/null 2>&1; then
    success "prettier $(prettier --version)"
  else
    warn "prettier install skipped"
  fi
  export PATH="$HOME/.local/bin:$PATH"
  pip3 install --user --break-system-packages xmlformatter >/dev/null 2>&1 \
    || pip3 install --user xmlformatter >/dev/null 2>&1 || true
  success "xmlformatter installed"

  local stylua_tag stylua_asset
  stylua_tag=$(curl -fsSL https://api.github.com/repos/JohnnyMorganz/StyLua/releases/latest \
    | grep '"tag_name"' | cut -d'"' -f4)
  if [[ "$ARCH" == "arm64" ]]; then stylua_asset="stylua-linux-aarch64.zip"; else stylua_asset="stylua-linux-x86_64.zip"; fi
  curl -fsSL "https://github.com/JohnnyMorganz/StyLua/releases/download/${stylua_tag}/${stylua_asset}" -o "$TMP/stylua.zip"
  unzip -q -o "$TMP/stylua.zip" -d "$TMP/stylua"
  sudo install -m 755 "$TMP/stylua/stylua" /usr/local/bin/stylua
  success "$(stylua --version)"
}

# ── 6. Neovim itself ─────────────────────────────────────────────────────────
install_neovim() {
  log "Installing Neovim (latest stable)..."
  local tag asset dir
  tag=$(curl -fsSL https://api.github.com/repos/neovim/neovim/releases/latest \
    | grep '"tag_name"' | cut -d'"' -f4)
  if [[ "$ARCH" == "arm64" ]]; then asset="nvim-linux-arm64.tar.gz"; else asset="nvim-linux-x86_64.tar.gz"; fi
  dir="${asset%.tar.gz}"
  curl -fsSL "https://github.com/neovim/neovim/releases/download/${tag}/${asset}" -o "$TMP/$asset"
  sudo rm -rf "/opt/$dir"
  sudo tar -C /opt -xzf "$TMP/$asset"
  sudo ln -sf "/opt/$dir/bin/nvim" /usr/local/bin/nvim
  success "Neovim $(nvim --version | head -1) installed"
}

# ── 7. Git user configuration ────────────────────────────────────────────────
configure_git() {
  log "Configuring git user..."
  if confirm "Configure the global git user?" "Y"; then
    local cur_name cur_email name email
    cur_name=$(git config --global user.name 2>/dev/null || true)
    cur_email=$(git config --global user.email 2>/dev/null || true)
    name=$(ask "Git user.name" "$cur_name")
    email=$(ask "Git user.email" "$cur_email")
    [[ -n "$name" ]]  && git config --global user.name  "$name"  && success "user.name  = $name"
    [[ -n "$email" ]] && git config --global user.email "$email" && success "user.email = $email"
  else
    warn "Skipped git configuration"
  fi
}

# ── 8. Terminal multiplexer ──────────────────────────────────────────────────
configure_multiplexer() {
  log "Terminal multiplexer..."
  local choice
  choice=$(choose "Which terminal multiplexer do you want?" "tmux" "herdr")
  case "$choice" in
    tmux)
      sudo apt-get install -y tmux && success "tmux $(tmux -V | awk '{print $2}') installed"
      ;;
    herdr)
      # Official installer (herdr.dev/docs/install) — downloads the right
      # release binary for the platform and puts it on PATH.
      if curl -fsSL https://herdr.dev/install.sh | sh; then
        # shellcheck disable=SC2016
        add_path_line 'export PATH="$PATH:$HOME/.local/bin"'
        success "herdr installed via herdr.dev installer"
      else
        warn "herdr.dev installer failed — trying direct GitHub release binary..."
        local hasset
        if [[ "$ARCH" == "arm64" ]]; then hasset="herdr-linux-aarch64"; else hasset="herdr-linux-x86_64"; fi
        if curl -fsSL "https://github.com/ogulcancelik/herdr/releases/latest/download/${hasset}" -o "$TMP/herdr"; then
          mkdir -p "$HOME/.local/bin"
          install -m 755 "$TMP/herdr" "$HOME/.local/bin/herdr"
          # shellcheck disable=SC2016
          add_path_line 'export PATH="$PATH:$HOME/.local/bin"'
          success "herdr installed to ~/.local/bin"
        else
          warn "Could not install herdr automatically — see https://herdr.dev/docs/install/"
        fi
      fi
      ;;
  esac
}

# ── 9. Neovim config ─────────────────────────────────────────────────────────
install_config() {
  log "Neovim configuration..."
  if ! confirm "Install the Neovim configuration from this repo?" "Y"; then
    warn "Skipped Neovim config installation"
    INSTALL_NVIM_CONFIG=0
    return
  fi
  INSTALL_NVIM_CONFIG=1
  if [[ "$REPO_DIR" == "$NVIM_CONFIG" ]]; then
    success "Config already at $NVIM_CONFIG"
    return
  fi
  mkdir -p "$HOME/.config"
  if [[ -e "$NVIM_CONFIG" ]]; then
    local backup; backup="${NVIM_CONFIG}.backup.$(date +%s)"
    mv "$NVIM_CONFIG" "$backup"
    warn "Existing $NVIM_CONFIG moved to $backup"
  fi
  # Persist the clone so the config lives at a stable path.
  cp -a "$REPO_DIR" "$NVIM_CONFIG"
  OBSIDIAN_MARKER="$NVIM_CONFIG/.obsidian.disabled"
  success "Config installed at $NVIM_CONFIG"
}

# ── 10. Obsidian integration ─────────────────────────────────────────────────
configure_obsidian() {
  log "Obsidian integration..."
  if [[ "${INSTALL_NVIM_CONFIG:-0}" != "1" ]]; then
    warn "Neovim config not installed — skipping Obsidian step"
    return
  fi
  if confirm "Configure the Obsidian Neovim integration?" "Y"; then
    rm -f "$OBSIDIAN_MARKER"
    local vault; vault=$(ask "Obsidian vault path" "$HOME/vault/personal")
    mkdir -p "$vault" && success "Obsidian enabled (vault: $vault)"
  else
    : > "$OBSIDIAN_MARKER"
    success "Obsidian integration disabled"
  fi
}

# ── 11. Plugin sync ──────────────────────────────────────────────────────────
sync_plugins() {
  if [[ "${INSTALL_NVIM_CONFIG:-0}" != "1" ]]; then return; fi
  log "Installing Neovim plugins (this may take a while)..."
  nvim --headless '+Lazy! sync' +qa || warn "Plugin sync reported issues — run ':Lazy sync' inside Neovim"
  local fzf="$HOME/.local/share/nvim/lazy/telescope-fzf-native.nvim"
  [[ -d "$fzf" ]] && make -C "$fzf" --quiet && success "telescope-fzf-native built"
  success "Plugins installed"
}

# ── PATH helper ──────────────────────────────────────────────────────────────
add_path_line() { # append a line to ~/.bashrc once
  local line="$1" rc="$HOME/.bashrc"
  grep -qF "$line" "$rc" 2>/dev/null || echo "$line" >> "$rc"
}

# ── Main ─────────────────────────────────────────────────────────────────────
main() {
  echo -e "${BLUE}╭──────────────────────────────────────────╮${NC}"
  echo -e "${BLUE}│         WSL Automated Setup               │${NC}"
  echo -e "${BLUE}╰──────────────────────────────────────────╯${NC}"

  resolve_repo
  install_system_packages
  install_go
  install_dotnet
  install_node
  install_neovim
  install_nvim_tooling
  configure_git
  configure_multiplexer
  install_config
  configure_obsidian
  sync_plugins

  echo -e "\n${GREEN}Setup complete!${NC}"
  echo    "  • Open a new terminal (or 'source ~/.bashrc') to pick up PATH changes."
  echo    "  • Launch Neovim with: nvim"
  echo    "  • LSP servers (gopls, tsserver, …) auto-install via Mason on first open."
}

main "$@"
