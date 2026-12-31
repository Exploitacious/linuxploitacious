#!/bin/bash
# Cross-Platform Linux Setup Script (Stow, Zsh, OMZ, OMP, Tmux)

main() {
  # --- CLI ARGS ---
  # No arguments -> the interactive whiptail menu, exactly as before.
  # --run ITEM1,ITEM2 runs those menu items' functions directly and skips the
  # menu (non-interactive path, used by migrations). It also sets
  # LPX_NO_MIGRATE so a migration that shells back into --run can't recurse
  # into the migration runner. See README "--run flag".
  local RUN_ITEMS=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --run)
        if [ $# -lt 2 ] || [ -z "$2" ]; then
          echo "--run needs a comma-separated item list, e.g. --run CLITOOLS,STOW" >&2
          exit 2
        fi
        RUN_ITEMS="$2"; shift 2 ;;
      --run=*)
        RUN_ITEMS="${1#--run=}"
        [ -z "$RUN_ITEMS" ] && { echo "--run needs a comma-separated item list" >&2; exit 2; }
        shift ;;
      -h|--help)
        echo "Usage: $(basename "${BASH_SOURCE[0]:-shellSetup.sh}") [--run ITEM1,ITEM2,...]"
        echo "  (no args) interactive whiptail menu"
        echo "  --run     run the named menu items directly, non-interactively"
        exit 0 ;;
      *)
        echo "Unknown argument: $1 (try --help)" >&2; exit 2 ;;
    esac
  done
  if [ -n "$RUN_ITEMS" ]; then
    export LPX_NO_MIGRATE=1
  fi

  # 1. RECLAIM TTY: Prevent curl | bash from breaking interactive prompts.
  # Skipped under --run: that path is non-interactive and /dev/tty may be absent.
  if [ -z "$RUN_ITEMS" ]; then
    exec < /dev/tty
  fi

  # --- COLORS & FORMATTING ---
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  CYAN='\033[0;36m'
  NC='\033[0m' # No Color

  msg_info() { echo -e "${BLUE}[*] $1${NC}"; }
  msg_success() { echo -e "${GREEN}[+] $1${NC}"; }
  msg_warn() { echo -e "${YELLOW}[!] $1${NC}"; }
  msg_error() { echo -e "${RED}[x] $1${NC}"; }
  msg_header() { echo -e "\n${CYAN}=== $1 ===${NC}"; }

  # --- ASCII ART HEADER ---
  clear
  echo -e "${CYAN}"
  cat << "EOF"
   __    _                 _       _ _   
  / /   (_)_ __  _   ___  | |_ ___(_) |_ 
 / /    | | '_ \| | | \ \/ / '_ \ | __|
/ /___  | | | | | |_| |>  <| |_) | | |_ 
\____/  |_|_| |_|\__,_/_/\_\ .__/|_|\__|
                           |_|          
   Created by Alex Ivantsov @Exploitacious
EOF
  echo -e "${NC}"

  if [ "$EUID" -eq 0 ]; then
    msg_warn "Running as root."
    echo
    echo "  This works on single-user / root-only systems (VMs, containers,"
    echo "  pen-testing rigs) but is NOT recommended on machines with regular"
    echo "  user accounts. As root, every package postinstall (pnpm/npm/curl|bash)"
    echo "  runs with full system privileges, and configs deploy to /root only."
    echo
    echo "  If your machine has a standard user, exit and re-run as that user."
    echo
    msg_info "Continuing in 10s. Press 'q' or 'n' (then Enter) to abort, any other key to continue now."

    local secs=10 reply=""
    while [ "$secs" -gt 0 ]; do
      printf "\r  [%2ds] continuing as root... " "$secs"
      if read -r -t 1 -n 1 reply 2>/dev/null; then
        echo
        case "$reply" in
          q|Q|n|N) msg_error "Aborted by user."; exit 1 ;;
          *) break ;;
        esac
      fi
      secs=$((secs - 1))
    done
    echo
    msg_success "Proceeding as root."
  fi

  # 2. CONTEXT AWARENESS & BOOTSTRAPPING
  # If BASH_SOURCE is empty (piped) or doesn't have a .git folder, we are remote.
  REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$PWD}")" &> /dev/null && pwd)"

  if [ ! -d "$REPO_DIR/.git" ]; then
    msg_info "Remote execution detected. Bootstrapping environment..."
    
    # Ask for a password only when one is needed: sudo-rs refuses `sudo -n -v` and can
    # prompt for `sudo -v` although `sudo -n true` already works.
    sudo -n true 2>/dev/null || sudo -v

    # Validate/Install Git
    if ! command -v git &> /dev/null; then
      msg_warn "Git missing. Installing..."
      if [ -f /etc/debian_version ]; then
        sudo apt-get update && sudo apt-get install -y git
      elif [ -f /etc/arch-release ]; then
        sudo pacman -S --noconfirm --needed git
      elif [ -f /etc/redhat-release ]; then
        sudo dnf install -y git
      else
        msg_error "Unsupported OS for automatic Git installation. Install Git manually."
        exit 1
      fi
    fi

    # Configure Global Git Identity
    EXISTING_GIT_NAME=$(git config --global user.name 2>/dev/null)
    EXISTING_GIT_EMAIL=$(git config --global user.email 2>/dev/null)
    
    if [ -n "$EXISTING_GIT_NAME" ] && [ -n "$EXISTING_GIT_EMAIL" ]; then
      msg_info "Git identity already configured: $EXISTING_GIT_NAME <$EXISTING_GIT_EMAIL>"
    else
      msg_header "Configuring Git Global Identity"
      read -p "Enter Git User Name: " GIT_NAME
      read -p "Enter Git Email: " GIT_EMAIL

      if [ -z "$GIT_NAME" ] || [ -z "$GIT_EMAIL" ]; then
        msg_warn "Git identity not set — you'll need to configure it before committing."
      else
        git config --global user.name "$GIT_NAME"
        git config --global user.email "$GIT_EMAIL"
        msg_success "Git identity set to $GIT_NAME <$GIT_EMAIL>"
      fi
    fi

    # Clone Repository
    TARGET_DIR="$HOME/linuxploitacious"
    if [ ! -d "$TARGET_DIR" ]; then
      msg_info "Cloning repository to $TARGET_DIR..."
      git clone https://github.com/Exploitacious/linuxploitacious.git "$TARGET_DIR"
    else
      msg_warn "Directory $TARGET_DIR already exists. Pulling latest..."
      cd "$TARGET_DIR" && git pull
    fi

    # 3. THE HANDOFF: Execute the local script and kill the remote stream
    msg_info "Handoff to local repository execution..."
    cd "$TARGET_DIR" || exit 1
    chmod +x shellSetup.sh
    exec ./shellSetup.sh
  fi

  # --- LOCAL EXECUTION CONTINUES HERE ---
  sudo -n true 2>/dev/null || sudo -v

  # --- AUTO-SYNC WITH UPSTREAM ---
  # Re-runs from inside an existing clone never hit the bootstrap pull above,
  # so they used to drift behind origin. Sync now if the tree is clean.
  if [ -d "$REPO_DIR/.git" ]; then
    cd "$REPO_DIR" || exit 1
    # Mark the repo safe even when invoked under an unexpected uid
    git config --global --add safe.directory "$REPO_DIR" 2>/dev/null || true

    if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
      msg_warn "Working tree has uncommitted changes — skipping auto-pull."
      msg_warn "Commit/stash and re-run to sync with upstream."
    else
      msg_info "Syncing with upstream (git pull --ff-only)..."
      if git pull --ff-only 2>&1; then
        msg_success "Repository up to date."
      else
        msg_warn "Auto-pull failed (network, diverged history, or missing upstream). Continuing with local copy."
      fi
    fi
  fi

  # --- RUN-ONCE MIGRATIONS ---
  # After syncing with upstream, apply any pending fleet migrations so an
  # already-provisioned box picks up changes that aren't plain config edits.
  # LPX_NO_MIGRATE=1 skips this — the --run path sets it so a migration that
  # re-invokes this script can't recurse back into the runner. The stowed
  # lpx-migrate wins if present; on a first run (before STOW) fall back to the
  # copy in the freshly-pulled checkout. See migrations/README.md.
  if [ "${LPX_NO_MIGRATE:-0}" != "1" ]; then
    local _lpx_migrate=""
    if command -v lpx-migrate >/dev/null 2>&1; then
      _lpx_migrate="lpx-migrate"
    elif [ -x "$REPO_DIR/scripts/.local/bin/lpx-migrate" ]; then
      _lpx_migrate="$REPO_DIR/scripts/.local/bin/lpx-migrate"
    fi
    if [ -n "$_lpx_migrate" ]; then
      "$_lpx_migrate" || msg_warn "Migrations pending or failed (see output above)."
    fi
  fi

  # --- OS DETECTION ---
  if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS_ID=$ID
    OS_LIKE=$ID_LIKE
  else
    msg_error "Cannot detect Operating System."
    exit 1
  fi

  # Verify whiptail
  if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
    if ! command -v whiptail &> /dev/null; then sudo apt-get update && sudo apt-get install -y whiptail; fi
  elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
    if ! command -v whiptail &> /dev/null; then sudo pacman -S --noconfirm --needed libnewt; fi
  elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
    if ! command -v whiptail &> /dev/null; then sudo dnf install -y newt; fi
  fi

  # --- STOW PACKAGES (single source of truth; deploy_stow + setup_root_profile both reference this) ---
  # systemd/ lands user unit templates in ~/.config/systemd/user (currently the
  # herdr@.service headless-server template); stow folds into the existing dir.
  readonly STOW_PACKAGES=("fastfetch" "omp" "rustscan" "scripts" "tmux" "zsh" "bash" "btop" "superfile" "bat" "systemd" "herdr")

  # --- PACKAGE MANAGERS ---

  ensure_utf8_locale() {
    # Nerd Font glyphs (and most modern TUIs) require a UTF-8 locale.
    # Fresh containers / minimal images often default to LANG=C, which
    # renders icons as boxes or '?'. Make sure en_US.UTF-8 is generated
    # and set as the system default.
    msg_header "Ensuring UTF-8 locale (en_US.UTF-8)"

    local CURRENT_LANG="${LANG:-C}"
    if [[ "$CURRENT_LANG" == *"UTF-8"* || "$CURRENT_LANG" == *"utf8"* ]] \
       && locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then
      msg_info "UTF-8 locale already active ($CURRENT_LANG). Skipping."
      return 0
    fi

    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      sudo apt-get install -y locales >/dev/null 2>&1 || msg_warn "Could not install 'locales' package."
      if [ -f /etc/locale.gen ]; then
        sudo sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
      fi
      sudo locale-gen en_US.UTF-8 >/dev/null 2>&1
      sudo update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
    elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      if [ -f /etc/locale.gen ]; then
        sudo sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
      fi
      sudo locale-gen >/dev/null 2>&1
      echo "LANG=en_US.UTF-8" | sudo tee /etc/locale.conf >/dev/null
    elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
      sudo dnf install -y glibc-langpack-en >/dev/null 2>&1 || msg_warn "Could not install 'glibc-langpack-en'."
      if command -v localectl &> /dev/null; then
        sudo localectl set-locale LANG=en_US.UTF-8 2>/dev/null || \
          echo "LANG=en_US.UTF-8" | sudo tee /etc/locale.conf >/dev/null
      else
        echo "LANG=en_US.UTF-8" | sudo tee /etc/locale.conf >/dev/null
      fi
    else
      msg_warn "Unknown OS family; skipping locale setup."
      return 0
    fi

    # Apply to the current shell so the remainder of this script (and any
    # fc-cache / font rendering checks) sees the UTF-8 locale immediately.
    export LANG=en_US.UTF-8
    export LC_ALL=en_US.UTF-8

    msg_success "UTF-8 locale configured. Re-login for it to take effect in new shells."
  }

  install_nerd_fonts() {
    local FONT_DIR="/usr/local/share/fonts/NerdFonts"
    if [ -d "$FONT_DIR" ] && fc-list | grep -qi "Nerd Font"; then
      msg_info "Nerd Fonts already installed. Skipping."
      return 0
    fi

    msg_header "Installing Nerd Fonts (MesloLG - recommended for Oh My Posh)"
    sudo mkdir -p "$FONT_DIR"

    local MESLO_URL
    MESLO_URL=$(curl -s https://api.github.com/repos/ryanoasis/nerd-fonts/releases/latest | jq -r '.assets[] | select(.name == "Meslo.zip") | .browser_download_url')

    if [[ -z "$MESLO_URL" || "$MESLO_URL" == "null" ]]; then
      msg_error "Could not find Meslo Nerd Font download URL."
      return 1
    fi

    msg_info "Downloading MesloLG Nerd Font..."
    if wget -q "$MESLO_URL" -O /tmp/meslo-nf.zip; then
      sudo unzip -o /tmp/meslo-nf.zip -d "$FONT_DIR/" > /dev/null 2>&1
      rm /tmp/meslo-nf.zip
      sudo fc-cache -f
      msg_success "MesloLG Nerd Font installed. Set your terminal font to 'MesloLGM Nerd Font' for full symbol support."
    else
      msg_error "Failed to download Meslo Nerd Font."
      return 1
    fi
  }

  install_debian_base() {
    msg_header "Configuring Debian/Kali base"
    ensure_utf8_locale
    sudo apt-get update

    # Ensure software-properties-common is installed first
    sudo apt-get install -y software-properties-common

    msg_info "Upgrading system..."
    sudo apt-get update && sudo apt-get full-upgrade -y

    # Install base packages (stow, jq, etc.) first to ensure they exist for later steps
    # chafa renders images as terminal blocks — lets a headless box preview
    # screenshots/diagrams over SSH (grabit --queue uses it, and degrades to a
    # plain listing when absent, so this is a nicety rather than a dependency).
    # poppler-utils (pdftotext, pdftoppm) is what Claude Code's Read tool and every
    # agent PDF task call: without it a PDF read fails and the agent falls through a
    # cascade of Python PDF probes (about 100 failed calls in two weeks on three boxes).
    # imagemagick, sqlite3, shellcheck and golang-go are what agents reach for while
    # working (images, T3 and app databases, shell linting, Go tools): missing, they
    # work around the gap instead of doing the job.
    local DEBIAN_PKGS=(zsh stow git curl unzip tmux fzf gnupg2 xclip ffmpeg nmap build-essential wget jq btop tree chafa poppler-utils imagemagick sqlite3 shellcheck golang-go)
    if [[ "$OS_ID" == "kali" ]]; then DEBIAN_PKGS+=(kali-win-kex); fi

    msg_info "Installing packages: ${DEBIAN_PKGS[*]}"
    sudo apt-get install -y "${DEBIAN_PKGS[@]}"

    # Attempt Fastfetch installation separately to avoid blocking other packages
    if ! command -v fastfetch &> /dev/null; then
        msg_info "Attempting to install Fastfetch..."

        # 1. Try PPA for Ubuntu
        if [[ "$OS_ID" == "ubuntu" ]]; then
            msg_info "Trying Fastfetch PPA..."
            if ! grep -rq "zhangsongcui3336/fastfetch" /etc/apt/sources.list.d/ 2>/dev/null; then
                sudo add-apt-repository -y ppa:zhangsongcui3336/fastfetch 2>/dev/null && \
                  sudo apt-get update && sudo apt-get install -y fastfetch
            else
                sudo apt-get install -y fastfetch
            fi
        # 2. Try direct install (available in newer Debian/Kali)
        else
            sudo apt-get install -y fastfetch 2>/dev/null
        fi

        # 3. Manual Fallback using jq (which we just installed)
        if ! command -v fastfetch &> /dev/null; then
            msg_warn "Fastfetch not found in repos. Attempting robust manual install..."
            local FASTFETCH_URL
            FASTFETCH_URL=$(curl -s https://api.github.com/repos/fastfetch-cli/fastfetch/releases/latest | jq -r '.assets[] | select(.name | test("linux-amd64.deb")) | .browser_download_url' | head -n 1)

            if [[ -n "$FASTFETCH_URL" && "$FASTFETCH_URL" != "null" ]]; then
                msg_info "Downloading Fastfetch from: $FASTFETCH_URL"
                if wget -q "$FASTFETCH_URL" -O /tmp/fastfetch.deb; then
                    sudo apt-get install -y /tmp/fastfetch.deb
                    rm /tmp/fastfetch.deb
                    msg_success "Fastfetch installed manually."
                else
                    msg_error "Failed to download Fastfetch .deb"
                fi
            else
                msg_error "Could not find Fastfetch download URL."
            fi
        fi
    fi

    # Install Nerd Fonts for Oh My Posh / terminal symbol support
    install_nerd_fonts

    msg_success "Base packages installed."
  }

  install_arch_base() {
    msg_header "Configuring Arch base"
    ensure_utf8_locale
    sudo pacman -Syu --noconfirm
    
    local ARCH_PKGS=(zsh stow git curl wget unzip tmux fzf fastfetch gnupg2 xclip ffmpeg nmap base-devel jq btop tree poppler)
    msg_info "Installing packages: ${ARCH_PKGS[*]}"
    sudo pacman -S --noconfirm --needed "${ARCH_PKGS[@]}"

    if ! command -v yay &> /dev/null; then
      msg_info "Installing yay..."
      git clone https://aur.archlinux.org/yay.git /tmp/yay
      cd /tmp/yay && makepkg -si --noconfirm
      cd "$REPO_DIR" || exit 1
    fi

    # Install Nerd Fonts for Oh My Posh / terminal symbol support
    install_nerd_fonts

    msg_success "Base packages installed."
  }

  install_fedora_base() {
    msg_header "Configuring Fedora/RHEL base"
    ensure_utf8_locale
    sudo dnf upgrade -y

    local FEDORA_PKGS=(zsh stow git curl unzip tmux fzf gnupg2 xclip nmap wget jq btop tree poppler-utils)
    msg_info "Installing packages: ${FEDORA_PKGS[*]}"
    sudo dnf install -y "${FEDORA_PKGS[@]}"

    # Install Development Tools group (equivalent of build-essential)
    msg_info "Installing Development Tools group..."
    sudo dnf group install -y "Development Tools"

    # FFmpeg: try ffmpeg-free (Fedora default repos) then ffmpeg (RPM Fusion)
    if ! command -v ffmpeg &> /dev/null; then
        sudo dnf install -y ffmpeg-free 2>/dev/null || sudo dnf install -y ffmpeg 2>/dev/null || \
          msg_warn "FFmpeg unavailable in current repos. Enable RPM Fusion for full codec support."
    fi

    # Attempt Fastfetch installation separately
    if ! command -v fastfetch &> /dev/null; then
        msg_info "Attempting to install Fastfetch..."
        sudo dnf install -y fastfetch 2>/dev/null

        # Manual Fallback using jq (which we just installed)
        if ! command -v fastfetch &> /dev/null; then
            msg_warn "Fastfetch not found in repos. Attempting manual install..."
            local FASTFETCH_URL
            FASTFETCH_URL=$(curl -s https://api.github.com/repos/fastfetch-cli/fastfetch/releases/latest | jq -r '.assets[] | select(.name | test("linux-amd64\\.rpm$")) | .browser_download_url' | head -n 1)

            if [[ -n "$FASTFETCH_URL" && "$FASTFETCH_URL" != "null" ]]; then
                msg_info "Downloading Fastfetch from: $FASTFETCH_URL"
                if wget -q "$FASTFETCH_URL" -O /tmp/fastfetch.rpm; then
                    sudo dnf install -y /tmp/fastfetch.rpm
                    rm /tmp/fastfetch.rpm
                    msg_success "Fastfetch installed manually."
                else
                    msg_error "Failed to download Fastfetch .rpm"
                fi
            else
                msg_error "Could not find Fastfetch download URL."
            fi
        fi
    fi

    # Install Nerd Fonts for Oh My Posh / terminal symbol support
    install_nerd_fonts

    msg_success "Base packages installed."
  }

  install_cloudflared() {
    msg_header "Installing cloudflared (Cloudflare Tunnel + Access)"
    if command -v cloudflared >/dev/null 2>&1; then
      msg_info "cloudflared already installed: $(cloudflared --version 2>&1 | head -1)"
      return 0
    fi
    local CF_ARCH="amd64"
    case "$(uname -m)" in
      aarch64|arm64) CF_ARCH="arm64" ;;
      x86_64)        CF_ARCH="amd64" ;;
    esac
    local CF_TMP
    CF_TMP=$(mktemp -d)
    msg_info "Downloading cloudflared-linux-${CF_ARCH} from GitHub releases..."
    if ! curl -fsSL -o "$CF_TMP/cloudflared" \
         "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${CF_ARCH}"; then
      msg_error "cloudflared download failed."
      rm -rf "$CF_TMP"
      return 1
    fi
    sudo install -m 0755 "$CF_TMP/cloudflared" /usr/local/bin/cloudflared
    rm -rf "$CF_TMP"
    msg_success "cloudflared installed: $(cloudflared --version 2>&1 | head -1)"
  }

  install_superfile() {
    msg_header "Installing superfile (default terminal file manager)"
    if command -v spf >/dev/null 2>&1; then
      msg_info "superfile already installed: $(spf --version 2>&1 | head -1)"
      return 0
    fi
    local SPF_ARCH="amd64"
    case "$(uname -m)" in
      aarch64|arm64) SPF_ARCH="arm64" ;;
      x86_64)        SPF_ARCH="amd64" ;;
    esac
    local SPF_TMP SPF_TAG
    SPF_TMP=$(mktemp -d)
    # Asset names embed the tag (superfile-linux-v1.6.0-amd64.tar.gz), so resolve it first
    SPF_TAG=$(curl -s https://api.github.com/repos/yorukot/superfile/releases/latest | jq -r '.tag_name')
    if [ -z "$SPF_TAG" ] || [ "$SPF_TAG" = "null" ]; then
      msg_error "Could not resolve latest superfile release tag."
      rm -rf "$SPF_TMP"
      return 1
    fi
    msg_info "Downloading superfile-linux-${SPF_TAG}-${SPF_ARCH} from GitHub releases..."
    if ! curl -fsSL -o "$SPF_TMP/spf.tar.gz" \
         "https://github.com/yorukot/superfile/releases/latest/download/superfile-linux-${SPF_TAG}-${SPF_ARCH}.tar.gz"; then
      msg_error "superfile download failed."
      rm -rf "$SPF_TMP"
      return 1
    fi
    tar -xzf "$SPF_TMP/spf.tar.gz" -C "$SPF_TMP"
    # find the binary rather than hardcoding the archive's internal layout
    local SPF_BIN
    SPF_BIN=$(find "$SPF_TMP" -type f -name spf | head -n 1)
    if [ -z "$SPF_BIN" ]; then
      msg_error "spf binary not found inside superfile release archive."
      rm -rf "$SPF_TMP"
      return 1
    fi
    sudo install -m 0755 "$SPF_BIN" /usr/local/bin/spf
    rm -rf "$SPF_TMP"
    msg_success "superfile installed: $(spf --version 2>&1 | head -1)"
  }

  install_herdr() {
    # Pin the version deliberately: herdr ships breaking changes roughly weekly,
    # so tracking "latest" would drift the fleet unpredictably. Bump this by a
    # considered migration (edit here, add a migrations/*.sh that re-runs the
    # installer), never automatically.
    # 0.9.3 since 2026-11-04: herdr-web 0.6.1 (rc-web hub and bridges) needs a Herdr daemon of
    # 0.9.0 or newer (protocol 22); 0.8.2 made a fresh box's hub crash-loop. t3cowork has run
    # the 0.9.3 release asset since 2026-10-03 (same sha256 as below).
    local HERDR_VERSION="0.9.3"
    # Release-asset checksums, pinned alongside the version (recompute on bump:
    # curl -fsSL <asset-url> | sha256sum).
    local HERDR_SHA256_x86_64="18a8dc65f1c2fa485884344356dea1cfd911c6f06cf46fa78e193f4087f4dba7"
    local HERDR_SHA256_aarch64="4de7aa3e25678812e92960de64f7c2aaa1bca1f0f80a3c5e559837e231e1f5c0"

    msg_header "Installing herdr ${HERDR_VERSION} (multiplexer for AI coding agents)"
    mkdir -p "$HOME/.local/bin"

    # Arch-aware release asset (herdr-linux-x86_64 / herdr-linux-aarch64).
    local HERDR_ARCH
    case "$(uname -m)" in
      x86_64)        HERDR_ARCH="x86_64"  ;;
      aarch64|arm64) HERDR_ARCH="aarch64" ;;
      *) msg_error "Unsupported arch '$(uname -m)' for herdr — skipping."; return 1 ;;
    esac

    # User-level install (no sudo): herdr is a per-user tool and its per-session
    # server runs under the login user, so it belongs in ~/.local/bin.
    local HERDR_BIN="$HOME/.local/bin/herdr" need_install=1 cur=""
    if [ -x "$HERDR_BIN" ]; then
      cur="$("$HERDR_BIN" --version 2>/dev/null | awk '{print $2}')"
      if [ "$cur" = "$HERDR_VERSION" ]; then
        msg_info "herdr ${HERDR_VERSION} already installed. Skipping binary."
        need_install=0
      else
        msg_info "herdr ${cur:-unknown} present — upgrading (${cur:-unknown} -> ${HERDR_VERSION})."
      fi
    fi

    if [ "$need_install" -eq 1 ]; then
      local HERDR_TMP url
      HERDR_TMP="$(mktemp -d)"
      url="https://github.com/herdrdev/herdr/releases/download/v${HERDR_VERSION}/herdr-linux-${HERDR_ARCH}"
      msg_info "Downloading herdr-linux-${HERDR_ARCH} v${HERDR_VERSION}..."
      if ! curl -fsSL -o "$HERDR_TMP/herdr" "$url"; then
        msg_error "herdr download failed: $url"
        rm -rf "$HERDR_TMP"
        return 1
      fi
      local want got
      want="$(eval echo "\$HERDR_SHA256_${HERDR_ARCH}")"
      got="$(sha256sum "$HERDR_TMP/herdr" | awk '{print $1}')"
      if [ "$got" != "$want" ]; then
        msg_error "herdr checksum mismatch (got ${got:0:12}…, want ${want:0:12}…) — refusing to install."
        rm -rf "$HERDR_TMP"
        return 1
      fi
      install -m 0755 "$HERDR_TMP/herdr" "$HERDR_BIN"
      rm -rf "$HERDR_TMP"
      if "$HERDR_BIN" --version >/dev/null 2>&1; then
        msg_success "herdr installed: $("$HERDR_BIN" --version 2>&1 | head -1)"
      else
        msg_warn "herdr installed to $HERDR_BIN but --version check failed."
      fi
    fi

    # zsh completion. No other tool here ships a generated-completions dir
    # (zoxide/pyenv/nvm init at runtime; extras come from the zsh-completions OMZ
    # plugin), so herdr generates a file into a standard fpath dir. .zshrc adds
    # that dir to fpath (guarded, before compinit). Runs on both the fresh and
    # idempotent-skip paths so a box provisioned before this step picks it up.
    local comp_dir="$HOME/.local/share/zsh/completions"
    mkdir -p "$comp_dir"
    if "$HERDR_BIN" completion zsh > "$comp_dir/_herdr" 2>/dev/null && [ -s "$comp_dir/_herdr" ]; then
      msg_success "herdr zsh completion written to $comp_dir/_herdr"
    else
      rm -f "$comp_dir/_herdr"
      msg_warn "herdr completion generation failed — skipping."
    fi

    # NOTE: herdr is intentionally NOT in the default/auto-selected menu set and
    # has NO fleet migration — activating it across the fleet is a pending
    # operator decision, so it stays opt-in (menu item OFF) until that call.
  }

  install_cli_tools() {
    msg_header "Installing Modern CLI Tools"
    mkdir -p "$HOME/.local/bin"

    # Two arch spellings: dpkg (amd64/arm64) for .debs, rust triples
    # (x86_64/aarch64) for the rust-built release tarballs, and the
    # lazygit/lazydocker "x86_64/arm64" spelling.
    local uname_m deb_arch rust_arch lg_arch
    uname_m="$(uname -m)"
    case "$uname_m" in
      x86_64)        deb_arch="amd64"; rust_arch="x86_64";  lg_arch="x86_64" ;;
      aarch64|arm64) deb_arch="arm64"; rust_arch="aarch64"; lg_arch="arm64"  ;;
      *) msg_warn "Unrecognized arch '$uname_m' — release-binary tools will be skipped."; deb_arch=""; rust_arch=""; lg_arch="" ;;
    esac

    local is_debian=0
    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      is_debian=1
    fi

    local is_arch=0
    if [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      is_arch=1
    fi

    # Is a package actually installable from the configured apt repos? Lets us
    # queue only what exists here (eza/git-delta are absent on older Debian).
    _apt_has() {
      local c; c="$(apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/{print $2}')"
      [ -n "$c" ] && [ "$c" != "(none)" ]
    }

    _cli_latest_tag() {
      curl -fsSL "https://api.github.com/repos/$1/releases/latest" 2>/dev/null | jq -r '.tag_name // empty'
    }

    # Fetch a release tarball, install the named binary, verify it runs.
    _cli_install_tarball() {
      local repo="$1" tag="$2" asset="$3" bin="$4" dest="$5" tmp found
      tmp="$(mktemp -d)"
      msg_info "Downloading $asset ..."
      if ! curl -fsSL -o "$tmp/dl.tar.gz" "https://github.com/$repo/releases/download/$tag/$asset"; then
        msg_warn "Download failed: $repo $asset"; rm -rf "$tmp"; return 1
      fi
      if ! tar -xzf "$tmp/dl.tar.gz" -C "$tmp" 2>/dev/null; then
        msg_error "Extract failed: $asset"; rm -rf "$tmp"; return 1
      fi
      found="$(find "$tmp" -type f -name "$bin" | head -n1)"
      if [ -z "$found" ]; then
        msg_error "$bin not found inside $asset"; rm -rf "$tmp"; return 1
      fi
      sudo install -m 0755 "$found" "$dest/$bin"
      rm -rf "$tmp"
      if "$dest/$bin" --version >/dev/null 2>&1; then
        msg_success "$bin installed: $("$dest/$bin" --version 2>&1 | head -1)"
      else
        msg_warn "$bin installed to $dest but --version check failed."
      fi
    }

    # --- apt-provided tools (Debian family) ---
    if [ "$is_debian" -eq 1 ]; then
      msg_info "Refreshing apt index..."
      sudo apt-get update -qq || msg_warn "apt-get update failed — continuing with the current index."

      # command already present? skip. else queue its package if the repo has it.
      local -a apt_pkgs=()
      command -v batcat >/dev/null 2>&1 || command -v bat >/dev/null 2>&1 || { _apt_has bat && apt_pkgs+=(bat); }
      command -v fdfind >/dev/null 2>&1 || command -v fd >/dev/null 2>&1 || { _apt_has fd-find && apt_pkgs+=(fd-find); }
      command -v rg >/dev/null 2>&1 || { _apt_has ripgrep && apt_pkgs+=(ripgrep); }
      # jq: the GitHub-release installs below parse the API with it. On a fresh
      # box the CLITOOLS migration can run before BASE installs jq — own the dep.
      command -v jq >/dev/null 2>&1 || { _apt_has jq && apt_pkgs+=(jq); }
      command -v zoxide >/dev/null 2>&1 || { _apt_has zoxide && apt_pkgs+=(zoxide); }
      command -v tldr >/dev/null 2>&1 || command -v tealdeer >/dev/null 2>&1 || { _apt_has tealdeer && apt_pkgs+=(tealdeer); }
      command -v eza >/dev/null 2>&1 || { _apt_has eza && apt_pkgs+=(eza); }
      command -v inotifywait >/dev/null 2>&1 || { _apt_has inotify-tools && apt_pkgs+=(inotify-tools); }

      if [ "${#apt_pkgs[@]}" -gt 0 ]; then
        msg_info "Installing via apt: ${apt_pkgs[*]}"
        if ! sudo apt-get install -y "${apt_pkgs[@]}"; then
          # Fail loudly: a half-installed set (or no sudo under --run) must not
          # look like success — the migration's fail-closed path depends on it.
          msg_error "apt install failed for: ${apt_pkgs[*]}"
          return 1
        fi
      else
        msg_info "All apt-provided CLI tools already present or unavailable."
      fi

      command -v eza >/dev/null 2>&1 || msg_warn "eza unavailable via apt on this release — tree aliases (lt/lta) stay inactive until it is installed."

    # --- pacman-provided tools (Arch family) ---
    # Arch ships all of these in the official repos, including the lazygit/
    # git-delta/dust/jq that the Debian path pulls from GitHub releases below.
    # So pacman is the single install source here; the release-binary sections
    # downstream find delta/dust/lazygit already present (command -v checks) and
    # skip. lazydocker is AUR-only, so it goes through yay.
    elif [ "$is_arch" -eq 1 ]; then
      msg_info "Installing via pacman: bat eza fd zoxide ripgrep tealdeer inotify-tools lazygit git-delta dust jq"
      # --needed makes this idempotent (already-present packages are skipped).
      # Fail loudly, same contract as the apt path: a half-installed set (or no
      # sudo under --run) must not look like success — the CLITOOLS migration's
      # fail-closed path depends on a non-zero exit here.
      if ! sudo pacman -S --noconfirm --needed bat eza fd zoxide ripgrep tealdeer inotify-tools lazygit git-delta dust jq; then
        msg_error "pacman install failed for the CLI toolset."
        return 1
      fi
      # lazydocker is not in the official repos — build it from the AUR via yay.
      # yay is optional on a box, so its absence is a skip-with-note, never a
      # hard fail. yay runs unprivileged (makepkg refuses root) and calls sudo
      # for the pacman step itself.
      if command -v yay >/dev/null 2>&1; then
        yay -S --noconfirm --needed lazydocker || msg_warn "lazydocker (AUR) build failed — skipping."
      else
        msg_info "yay not found — skipping lazydocker (AUR). Install yay, then re-run CLITOOLS to add it."
      fi
    else
      msg_warn "Non-Debian system: skipping apt tools (bat/fd/ripgrep/zoxide/tealdeer/eza/inotify-tools). Install them with your package manager; the release-binary tools below still run."
    fi

    # --- Debian binary-name reconciliation: batcat -> bat, fdfind -> fd ---
    if command -v batcat >/dev/null 2>&1 && ! command -v bat >/dev/null 2>&1; then
      ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
      msg_success "Linked bat -> $(command -v batcat)"
    fi
    if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
      ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
      msg_success "Linked fd -> $(command -v fdfind)"
    fi

    # --- delta (git-delta): apt if available, else latest GitHub .deb ---
    if command -v delta >/dev/null 2>&1; then
      msg_info "delta already installed: $(delta --version 2>&1 | head -1)"
    elif [ "$is_debian" -eq 1 ] && _apt_has git-delta; then
      sudo apt-get install -y git-delta && msg_success "delta installed via apt."
    elif [ -n "$deb_arch" ] && command -v jq >/dev/null 2>&1; then
      local dtag dtmp
      dtag="$(_cli_latest_tag dandavison/delta)"
      if [ -n "$dtag" ]; then
        dtmp="$(mktemp -d)"
        if curl -fsSL -o "$dtmp/delta.deb" "https://github.com/dandavison/delta/releases/download/${dtag}/git-delta_${dtag}_${deb_arch}.deb"; then
          sudo apt-get install -y "$dtmp/delta.deb" && msg_success "delta installed: $(delta --version 2>&1 | head -1)"
        else
          msg_warn "delta .deb download failed — skipping."
        fi
        rm -rf "$dtmp"
      else
        msg_warn "Could not resolve latest delta release — skipping."
      fi
    else
      msg_warn "delta skipped (needs jq + a known arch, or apt git-delta)."
    fi

    # --- dust: GitHub release binary, arch-aware; fall back to apt ncdu ---
    if command -v dust >/dev/null 2>&1; then
      msg_info "dust already installed: $(dust --version 2>&1 | head -1)"
    elif [ -n "$rust_arch" ] && command -v jq >/dev/null 2>&1; then
      local utag
      utag="$(_cli_latest_tag bootandy/dust)"
      if [ -z "$utag" ] || ! _cli_install_tarball bootandy/dust "$utag" "dust-${utag}-${rust_arch}-unknown-linux-gnu.tar.gz" dust /usr/local/bin; then
        msg_warn "dust install failed — falling back to apt ncdu."
        [ "$is_debian" -eq 1 ] && { sudo apt-get install -y ncdu || msg_warn "ncdu fallback also failed."; }
      fi
    else
      msg_warn "dust skipped (needs jq + a known arch); trying apt ncdu instead."
      [ "$is_debian" -eq 1 ] && { sudo apt-get install -y ncdu || true; }
    fi

    # --- lazygit + lazydocker: GitHub release tarballs -> /usr/local/bin ---
    # (Follows install_superfile: sudo install -m 0755 into /usr/local/bin.)
    if [ -n "$lg_arch" ] && command -v jq >/dev/null 2>&1; then
      if command -v lazygit >/dev/null 2>&1; then
        msg_info "lazygit already installed: $(lazygit --version 2>&1 | head -1)"
      else
        local lgtag lgver
        lgtag="$(_cli_latest_tag jesseduffield/lazygit)"; lgver="${lgtag#v}"
        [ -n "$lgtag" ] && _cli_install_tarball jesseduffield/lazygit "$lgtag" "lazygit_${lgver}_linux_${lg_arch}.tar.gz" lazygit /usr/local/bin \
          || msg_warn "lazygit install skipped/failed."
      fi
      if command -v lazydocker >/dev/null 2>&1; then
        msg_info "lazydocker already installed: $(lazydocker --version 2>&1 | head -1)"
      else
        local ldtag ldver
        ldtag="$(_cli_latest_tag jesseduffield/lazydocker)"; ldver="${ldtag#v}"
        [ -n "$ldtag" ] && _cli_install_tarball jesseduffield/lazydocker "$ldtag" "lazydocker_${ldver}_Linux_${lg_arch}.tar.gz" lazydocker /usr/local/bin \
          || msg_warn "lazydocker install skipped/failed."
      fi
    else
      msg_warn "lazygit/lazydocker skipped (needs jq + a known arch)."
    fi

    # --- git + delta wiring (idempotent; only when delta is present) ---
    if command -v delta >/dev/null 2>&1; then
      msg_info "Wiring git to use delta..."
      git config --global core.pager delta
      git config --global interactive.diffFilter "delta --color-only"
      git config --global delta.navigate true
      git config --global delta.line-numbers true
      # zdiff3 shows the common ancestor in conflicts — easier merges with delta.
      git config --global merge.conflictStyle zdiff3
      msg_success "git delta integration configured."
    fi

    # --- bat theme cache ---
    # bat only registers a custom theme after `bat cache --build`. Run it once
    # the Catppuccin Mocha .tmTheme is stowed (bat/ package). On a CLITOOLS-only
    # run before STOW the theme isn't there yet; it activates on the next STOW.
    local bat_bin=""
    command -v bat >/dev/null 2>&1 && bat_bin="bat"
    [ -z "$bat_bin" ] && command -v batcat >/dev/null 2>&1 && bat_bin="batcat"
    if [ -n "$bat_bin" ]; then
      local bat_theme_dir="${XDG_CONFIG_HOME:-$HOME/.config}/bat/themes" t found_theme=0
      for t in "$bat_theme_dir"/*.tmTheme; do [ -e "$t" ] && { found_theme=1; break; }; done
      if [ "$found_theme" -eq 1 ]; then
        msg_info "Building bat theme cache..."
        "$bat_bin" cache --build >/dev/null 2>&1 && msg_success "bat theme cache built (Catppuccin Mocha)." || msg_warn "bat cache --build failed."
      else
        msg_info "bat theme not stowed yet — run STOW, then re-run CLITOOLS to activate Catppuccin Mocha."
      fi
    fi

    msg_success "Modern CLI tools step complete."
  }

  # The `vpn` helper stows to ~/.local/bin on every box, but it is only a
  # wrapper — without the vendor CLI behind it, `vpn` dies with exit 127.
  # This installs the binary so the stowed helper and the vpnoff/vpnstatus
  # aliases actually work on a fresh machine.
  install_nordvpn() {
    msg_header "Installing NordVPN CLI (backs the stowed 'vpn' helper)"
    if command -v nordvpn >/dev/null 2>&1; then
      msg_info "NordVPN already installed: $(nordvpn --version 2>&1 | head -1)"
      return 0
    fi
    local NORD_TMP
    NORD_TMP=$(mktemp -d)
    msg_info "Downloading official NordVPN installer..."
    if ! curl -fsSL -o "$NORD_TMP/install.sh" \
         "https://downloads.nordcdn.com/apps/linux/install.sh"; then
      msg_error "NordVPN installer download failed."
      rm -rf "$NORD_TMP"
      return 1
    fi
    # -n is the vendor script's non-interactive flag (it passes -y to
    # apt/yum/dnf and -n to zypper). It exposes no recommends switch, and its
    # internal apt-get calls run under its own sudo, so APT_CONFIG from here
    # would not reach them: on Debian hosts the nordvpn package's
    # "Recommends: nordvpn-gui" is pulled unless the box sets
    # APT::Install-Recommends "0" globally. Not worth fighting the vendor
    # script — headless nodes can drop the GUI afterwards. See README "VPN".
    if ! sh "$NORD_TMP/install.sh" -n; then
      msg_error "NordVPN install failed. Retry: curl -fsSL https://downloads.nordcdn.com/apps/linux/install.sh | sh -s -- -n"
      rm -rf "$NORD_TMP"
      return 1
    fi
    rm -rf "$NORD_TMP"

    # The installer adds the invoking user itself; this is the idempotent
    # belt-and-braces for the SUDO_USER case and for re-runs. Group membership
    # is what grants access to the nordvpnd socket.
    if [ "$EUID" -ne 0 ]; then
      local TARGET_USER="${SUDO_USER:-$USER}"
      if ! id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx nordvpn; then
        sudo usermod -aG nordvpn "$TARGET_USER"
        msg_warn "Added $TARGET_USER to 'nordvpn' group. Log out + back in (or 'newgrp nordvpn') for it to take effect."
      else
        msg_info "$TARGET_USER already in nordvpn group."
      fi
    fi

    msg_success "NordVPN CLI installed: $(nordvpn --version 2>&1 | head -1)"
    # Login is deliberately never scripted — it is interactive (browser + MFA)
    # or needs a per-operator access token. One manual step per box.
    msg_info "Run 'nordvpn login' to finish (headless: 'nordvpn login --token <TOKEN>')."
  }

  install_brave() {
    msg_header "Installing Brave Browser"
    
    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      sudo apt-get install -y curl
      sudo curl -fsSLo /usr/share/keyrings/brave-browser-archive-keyring.gpg https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg
      echo "deb [signed-by=/usr/share/keyrings/brave-browser-archive-keyring.gpg] https://brave-browser-apt-release.s3.brave.com/ stable main" | sudo tee /etc/apt/sources.list.d/brave-browser-release.list > /dev/null
      sudo apt-get update && sudo apt-get install -y brave-browser
    elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      if ! command -v yay &> /dev/null; then
        msg_error "yay not found. Please install yay first or run BASE option."
        return 1
      fi
      yay -S --noconfirm brave-bin
    elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
      sudo rpm --import https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
      cat << 'BRAVEREPO' | sudo tee /etc/yum.repos.d/brave-browser.repo > /dev/null
[brave-browser]
name=Brave Browser
baseurl=https://brave-browser-rpm-release.s3.brave.com/$basearch
enabled=1
gpgcheck=1
gpgkey=https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
BRAVEREPO
      sudo dnf install -y brave-browser
    fi
    msg_success "Brave Browser installed."
  }

  setup_root_profile() {
    msg_header "Setting up Root Profile"
    
    if [ "$EUID" -eq 0 ]; then
      msg_error "This option must be run as a regular user, not as root."
      return 1
    fi
    
    msg_info "Ensuring system packages are installed..."
    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      sudo apt-get install -y btop tmux fzf zsh
    elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      sudo pacman -S --noconfirm --needed btop tmux fzf zsh
    elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
      sudo dnf install -y btop tmux fzf zsh
    fi
    
    # zsh path differs across distros: /usr/bin/zsh (Debian/Ubuntu),
    # /bin/zsh (Arch), /usr/local/bin/zsh (compiled). Autodetect.
    local ZSH_BIN
    ZSH_BIN="$(command -v zsh)"
    if [[ -z "$ZSH_BIN" ]]; then
      msg_warn "zsh not on PATH after install — skipping root chsh"
    else
      if ! grep -qxF "$ZSH_BIN" /etc/shells; then
        echo "$ZSH_BIN" | sudo tee -a /etc/shells >/dev/null
      fi
      sudo chsh -s "$ZSH_BIN" root
      msg_success "Root shell set to $ZSH_BIN"
    fi
    
    # Use `sudo test` — /root isn't readable as the primary user, so a bare
    # `[ -d /root/... ]` always returns false and we end up trying to clone
    # into a populated dir, which fails non-idempotently.
    if ! sudo test -d "/root/.oh-my-zsh"; then
      msg_info "Installing Oh My Zsh for root..."
      sudo git clone https://github.com/ohmyzsh/ohmyzsh.git /root/.oh-my-zsh
    fi

    local ROOT_ZSH_CUSTOM="/root/.oh-my-zsh/custom"
    declare -A ROOT_OMZ_PLUGINS=(
      [zsh-autosuggestions]="https://github.com/zsh-users/zsh-autosuggestions"
      [zsh-syntax-highlighting]="https://github.com/zsh-users/zsh-syntax-highlighting"
      [zsh-completions]="https://github.com/zsh-users/zsh-completions"
      [fzf-tab]="https://github.com/Aloxaf/fzf-tab"
    )
    for plugin in "${!ROOT_OMZ_PLUGINS[@]}"; do
      if ! sudo test -d "$ROOT_ZSH_CUSTOM/plugins/$plugin"; then
        msg_info "Installing OMZ plugin for root: $plugin"
        sudo git clone --depth 1 "${ROOT_OMZ_PLUGINS[$plugin]}" "$ROOT_ZSH_CUSTOM/plugins/$plugin" -q
      fi
    done

    if ! sudo test -f "/root/.local/bin/oh-my-posh"; then
      msg_info "Installing Oh My Posh for root..."
      sudo mkdir -p /root/.local/bin
      sudo curl -s https://ohmyposh.dev/install.sh | sudo bash -s -- -d /root/.local/bin
    fi
    
    if ! sudo test -d "/root/.tmux/plugins/tpm"; then
      msg_info "Installing Tmux Plugin Manager for root..."
      sudo git clone https://github.com/tmux-plugins/tpm /root/.tmux/plugins/tpm
    fi
    
    # Ensure Nerd Fonts are available for root's OMP themes
    install_nerd_fonts

    msg_info "Deploying configs to /root via stow..."
    cd "$REPO_DIR" || exit 1

    # NOTE: claude/ is excluded — ROOT shares ~/.claude via symlink (AI_DIRS block below)
    local PACKAGES=("${STOW_PACKAGES[@]}")
    local TS_ROOT
    TS_ROOT="$(date +%Y%m%d_%H%M%S)"
    for pkg in "${PACKAGES[@]}"; do
      if [ -d "$pkg" ]; then
        # Phase 1: drop any prior stow links
        sudo stow -D -t /root "$pkg" 2>/dev/null || true

        # Phase 2/3: back up real files in /root that would conflict with stow.
        # /root/.bashrc ships as a real file from skel; without this, stow aborts.
        while IFS= read -r src_file; do
          local rel_path="${src_file#$pkg/}"
          local dest_file="/root/$rel_path"
          if sudo test -e "$dest_file" && ! sudo test -L "$dest_file"; then
            local backup_file="${dest_file}.backup_${TS_ROOT}"
            msg_warn "Backing up /root real file: $dest_file -> $backup_file"
            sudo mv "$dest_file" "$backup_file"
          fi
        done < <(find "$pkg" -type f)

        # Phase 4: ensure parent dirs exist (skip pkg-root)
        while IFS= read -r src_dir; do
          local rel_path="${src_dir#$pkg/}"
          [ -n "$rel_path" ] && sudo mkdir -p "/root/$rel_path"
        done < <(find "$pkg" -mindepth 1 -type d)

        if sudo stow -v -t /root "$pkg" 2>&1; then
          msg_success "Stowed to /root: $pkg"
        else
          msg_error "Failed to stow to /root: $pkg"
        fi
      fi
    done
    
    msg_info "Sharing AI tool data with root (symlinks + ACLs)..."
    local PRIMARY_USER="$USER"
    local PRIMARY_HOME="$HOME"

    # Install ACL utilities for proper cross-user file access
    if ! command -v setfacl &> /dev/null; then
      msg_info "Installing ACL utilities..."
      if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
        sudo apt-get install -y acl
      elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
        sudo pacman -S --noconfirm acl
      elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
        sudo dnf install -y acl
      fi
    fi

    local AI_DIRS=(".claude" ".local/share/opencode")
    local AI_FILES=(".claude.json")

    # Install Node/pnpm and AI CLIs for root BEFORE symlinking AI_DIRS.
    # Installers may stat/clobber their own config dirs; doing this first keeps
    # them away from the user's live state, and the AI_DIRS merge step below
    # will fold any data they wrote into the primary user's home.
    if ! sudo test -d "/root/.nvm"; then
      msg_info "Installing NVM for root..."
      sudo -i bash -c 'curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.4/install.sh | bash'
    fi

    msg_info "Installing Node.js and pnpm for root..."
    sudo -i bash << 'ROOTNVM'
export NVM_DIR="/root/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
nvm install --lts
nvm use --lts
corepack enable pnpm
ROOTNVM

    if ! sudo test -d "/root/.pyenv"; then
      msg_info "Installing pyenv for root..."
      sudo -i bash -c 'curl -fsSL https://pyenv.run | bash'
    else
      msg_info "pyenv already installed for root; skipping."
    fi

    msg_info "Installing Python for root..."
    sudo -i bash << 'ROOTPY'
export PYENV_ROOT="/root/.pyenv"
export PATH="$PYENV_ROOT/bin:$PATH"
eval "$(pyenv init -)"
LATEST_PY=$(pyenv install --list | grep -E '^\s+3\.[0-9]+\.[0-9]+$' | tr -d ' ' | sort -V | tail -1)
if ! pyenv versions --bare | grep -qF "$LATEST_PY"; then
  pyenv install "$LATEST_PY"
fi
pyenv global "$LATEST_PY"
# pip-as-root is fine inside a pyenv prefix (per-version, not system-wide);
# silence the standard warning.
pip install --upgrade --root-user-action ignore pip setuptools wheel
ROOTPY

    msg_info "Installing AI CLIs for root (Claude Code, OpenCode)..."
    sudo -i bash << 'ROOTAI'
export NVM_DIR="/root/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
export PNPM_HOME="/root/.local/share/pnpm"
# Prepend ~/.local/bin so the Claude installer's post-install PATH check passes
# (it warns when its install dir is missing from PATH).
export PATH="$HOME/.local/bin:$PNPM_HOME:$PATH"

if command -v pnpm &> /dev/null; then
  pnpm remove -g @anthropic-ai/claude-code opencode-ai @google/gemini-cli >/dev/null 2>&1 || true
fi
if command -v npm &> /dev/null; then
  npm uninstall -g @anthropic-ai/claude-code opencode-ai @google/gemini-cli >/dev/null 2>&1 || true
fi
for shim in /root/.local/share/pnpm/claude /root/.local/share/pnpm/opencode /root/.local/share/pnpm/gemini; do
  if [ -e "$shim" ] || [ -L "$shim" ]; then
    rm -f "$shim"
  fi
done
if [ -d /root/.nvm/versions/node ]; then
  find /root/.nvm/versions/node -maxdepth 3 \( -name claude -o -name opencode -o -name gemini \) -delete 2>/dev/null || true
fi

curl -fsSL https://claude.ai/install.sh | bash
curl -fsSL https://opencode.ai/install | bash
ROOTAI

    if [ -L /root/.gemini ] || [ -e /root/.gemini ]; then
      msg_warn "Removing deprecated /root/.gemini..."
      sudo rm -rf /root/.gemini
    fi

    for dir in "${AI_DIRS[@]}"; do
      local SRC="$PRIMARY_HOME/$dir"
      local DST="/root/$dir"

      # Skip if source doesn't exist (tool not installed yet)
      if [ ! -d "$SRC" ]; then
        msg_info "Skipping $dir (not present in $PRIMARY_HOME)"
        continue
      fi

      # Already a correct symlink — just refresh ACLs
      if [ -L "$DST" ] && [ "$(readlink -f "$DST")" = "$(readlink -f "$SRC")" ]; then
        msg_info "$DST already linked correctly"
      else
        # Merge any unique data from root's copy into user's copy before replacing
        if [ -d "$DST" ] && [ ! -L "$DST" ]; then
          msg_info "Merging root's $dir data into $SRC before linking..."
          sudo cp -rn "$DST"/* "$SRC"/ 2>/dev/null || true
          sudo mv "$DST" "${DST}.bak.$(date +%Y%m%d_%H%M%S)"
          msg_warn "Root's original $dir backed up to ${DST}.bak.*"
        else
          sudo rm -rf "$DST"
        fi

        sudo mkdir -p "$(dirname "$DST")"
        sudo ln -s "$SRC" "$DST"
        msg_success "Linked: $DST -> $SRC"
      fi

      # Fix ownership and set ACLs for seamless cross-user access
      sudo chown -R "$PRIMARY_USER:$PRIMARY_USER" "$SRC"
      if command -v setfacl &> /dev/null; then
        sudo setfacl -R -m u:root:rwX "$SRC"
        sudo setfacl -R -d -m u:root:rwX "$SRC"
        sudo setfacl -R -m u:"$PRIMARY_USER":rwX "$SRC"
        sudo setfacl -R -d -m u:"$PRIMARY_USER":rwX "$SRC"
        msg_success "ACLs set on $SRC (both root and $PRIMARY_USER have full access)"
      else
        sudo chmod -R g+rw "$SRC"
        msg_warn "setfacl not available — falling back to group permissions on $SRC"
      fi
    done

    for file in "${AI_FILES[@]}"; do
      local SRC="$PRIMARY_HOME/$file"
      local DST="/root/$file"
      if [ -f "$SRC" ] || [ -L "$SRC" ]; then
        if [ -L "$DST" ] && [ "$(readlink -f "$DST")" = "$(readlink -f "$SRC")" ]; then
          msg_info "$DST already linked correctly"
        else
          # Back up root's copy if it's a real file
          if [ -f "$DST" ] && [ ! -L "$DST" ]; then
            sudo mv "$DST" "${DST}.bak.$(date +%Y%m%d_%H%M%S)"
          else
            sudo rm -f "$DST"
          fi
          sudo ln -s "$SRC" "$DST"
          msg_success "Linked: $DST -> $SRC"
        fi
        sudo chown "$PRIMARY_USER:$PRIMARY_USER" "$SRC"
        if command -v setfacl &> /dev/null; then
          sudo setfacl -m u:root:rw "$SRC"
          sudo setfacl -m u:"$PRIMARY_USER":rw "$SRC"
        fi
      fi
    done

    msg_success "Root profile setup complete. Run 'sudo -i' to use."
  }

  setup_swapfile() {
    msg_header "Setting up Swapfile"

    if [ -n "$(swapon --show=NAME --noheadings 2>/dev/null)" ]; then
      msg_info "Swap already active:"
      swapon --show
      return 0
    fi

    # Size = round(RAM in GB), min 2, max 32
    local RAM_GB
    RAM_GB=$(awk '/MemTotal/ {printf "%d", ($2/1024/1024)+0.5}' /proc/meminfo)
    [ "$RAM_GB" -lt 2 ] && RAM_GB=2
    [ "$RAM_GB" -gt 32 ] && RAM_GB=32

    local SWAPFILE=/swapfile
    if sudo test -e "$SWAPFILE"; then
      msg_warn "$SWAPFILE exists but is not active. Investigate manually; not touching it."
      return 1
    fi

    # Check free space — need RAM_GB + 1GB headroom on /
    local FREE_GB
    FREE_GB=$(df -BG --output=avail / | tail -1 | tr -dc '0-9')
    if [ "$FREE_GB" -lt $((RAM_GB + 1)) ]; then
      msg_error "Not enough free space on / (need ${RAM_GB}G + 1G headroom, have ${FREE_GB}G). Skipping."
      return 1
    fi

    # Detect FS type — btrfs needs special handling (chattr +C, no holes)
    local FS_TYPE
    FS_TYPE=$(df -T / | awk 'NR==2 {print $2}')
    if [ "$FS_TYPE" = "btrfs" ]; then
      msg_warn "Root is btrfs — fallocate creates holes; using btrfs-safe path."
      sudo touch "$SWAPFILE"
      sudo chattr +C "$SWAPFILE" 2>/dev/null || true
      sudo dd if=/dev/zero of="$SWAPFILE" bs=1M count=$((RAM_GB*1024)) status=progress
    else
      msg_info "Allocating ${RAM_GB}G swapfile at $SWAPFILE (fs: $FS_TYPE)..."
      if ! sudo fallocate -l "${RAM_GB}G" "$SWAPFILE" 2>/dev/null; then
        msg_warn "fallocate failed, falling back to dd..."
        sudo dd if=/dev/zero of="$SWAPFILE" bs=1M count=$((RAM_GB*1024)) status=progress
      fi
    fi

    sudo chmod 600 "$SWAPFILE"
    sudo mkswap "$SWAPFILE"
    sudo swapon "$SWAPFILE"

    if ! grep -qE "^${SWAPFILE}[[:space:]]" /etc/fstab; then
      echo "${SWAPFILE} none swap sw 0 0" | sudo tee -a /etc/fstab > /dev/null
      msg_success "Added swapfile entry to /etc/fstab."
    fi

    # Tune swappiness — low so swap is emergency-only on a workstation/VM
    if [ ! -f /etc/sysctl.d/99-swappiness.conf ]; then
      echo 'vm.swappiness=10' | sudo tee /etc/sysctl.d/99-swappiness.conf > /dev/null
      sudo sysctl -q --system
      msg_success "vm.swappiness=10 (swap reserved for memory pressure)."
    fi

    msg_success "Swap active: $(swapon --show=NAME,SIZE --noheadings | head -1)"
  }

  install_docker() {
    msg_header "Installing Docker Engine"

    if command -v docker &> /dev/null && docker --version &> /dev/null; then
      msg_info "Docker already installed: $(docker --version)"
    else
      if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
        msg_info "Installing Docker via official APT repo..."
        sudo apt-get update
        sudo apt-get install -y ca-certificates curl gnupg
        sudo install -m 0755 -d /etc/apt/keyrings

        # Kali ships with Debian-derived sources; force docker repo to match Debian codename
        local DOCKER_CODENAME="$VERSION_CODENAME"
        if [[ "$OS_ID" == "kali" ]] || [ -z "$DOCKER_CODENAME" ]; then
          DOCKER_CODENAME="bookworm"
        fi
        local DOCKER_OS="debian"
        if [[ "$OS_ID" == "ubuntu" ]]; then DOCKER_OS="ubuntu"; fi

        curl -fsSL "https://download.docker.com/linux/${DOCKER_OS}/gpg" | \
          sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
        sudo chmod a+r /etc/apt/keyrings/docker.gpg

        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/${DOCKER_OS} ${DOCKER_CODENAME} stable" | \
          sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

        sudo apt-get update
        sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
        sudo pacman -S --noconfirm --needed docker docker-compose
      elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
        sudo dnf -y install dnf-plugins-core
        sudo dnf config-manager --add-repo https://download.docker.com/linux/fedora/docker-ce.repo
        sudo dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      else
        msg_error "Unsupported OS for Docker auto-install."
        return 1
      fi
      msg_success "Docker installed: $(docker --version)"
    fi

    # Enable + start daemon
    if command -v systemctl &> /dev/null; then
      sudo systemctl enable --now docker.service containerd.service 2>/dev/null || true
    fi

    # Add current user to docker group (skip if root)
    if [ "$EUID" -ne 0 ]; then
      local TARGET_USER="${SUDO_USER:-$USER}"
      if ! id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx docker; then
        sudo usermod -aG docker "$TARGET_USER"
        msg_warn "Added $TARGET_USER to 'docker' group. Log out + back in (or 'newgrp docker') for it to take effect."
      else
        msg_info "$TARGET_USER already in docker group."
      fi
    fi

    # Smoke test (won't fail script if daemon isn't ready yet)
    if sudo docker run --rm hello-world &> /dev/null; then
      msg_success "Docker smoke test passed."
    else
      msg_warn "Docker smoke test skipped or failed — daemon may need a moment."
    fi
  }

  setup_tmux_persistence() {
    msg_header "Setting up Tmux Persistence (auto-attach + systemd boot)"

    if ! command -v tmux &> /dev/null; then
      msg_info "Installing tmux..."
      if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
        sudo apt-get install -y tmux
      elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
        sudo pacman -S --noconfirm --needed tmux
      elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
        sudo dnf install -y tmux
      fi
    fi

    # The .zshrc/.bashrc shipped by this repo already contains the SSH auto-attach snippet,
    # so re-stow is enough to wire it up. Just inform the user.
    msg_info "SSH auto-attach snippet ships in stowed .zshrc/.bashrc (deploys via STOW step)."

    if [ "$EUID" -eq 0 ]; then
      msg_warn "Running as root — skipping systemd --user unit setup."
      return 0
    fi

    # systemd user unit so the 'main' session survives reboots
    local UNIT_DIR="$HOME/.config/systemd/user"
    local UNIT_FILE="$UNIT_DIR/tmux-main.service"
    mkdir -p "$UNIT_DIR"

    local TMUX_BIN
    TMUX_BIN="$(command -v tmux)"

    # Oneshot on purpose: the unit only ENSURES 'main' exists; it must never
    # own the tmux server's lifecycle. The old Type=forking unit tracked the
    # server as MainPID with Restart=on-failure — when the last session died,
    # the server exited, systemd "repaired" it, and tmux-continuum resurrected
    # archived Claude sessions as context-less impostors (2026-07-15 incident).
    # No ExecStop and KillMode=process: stopping this unit never kills the
    # server, which hosts every other session on the box.
    cat > "$UNIT_FILE" <<EOF
[Unit]
Description=tmux default session (main)
Documentation=man:tmux(1)
After=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '${TMUX_BIN} has-session -t =main 2>/dev/null || ${TMUX_BIN} new-session -d -s main'
KillMode=process

[Install]
WantedBy=default.target
EOF

    msg_success "Wrote $UNIT_FILE"

    # Per-pane memory cap: a leaking process in any tmux pane (observed with
    # Claude Code 2.1.x, which can balloon a session to 7GB+ and swap-storm
    # the host) hits cgroup-OOM at 6G and dies alone instead of taking the
    # box down. Prefix drop-in applies to every tmux-spawn-*.scope.
    local CAP_DIR="$UNIT_DIR/tmux-spawn-.scope.d"
    mkdir -p "$CAP_DIR"
    cat > "$CAP_DIR/memory-cap.conf" <<'EOF'
[Scope]
MemoryMax=6G
MemorySwapMax=2G
EOF
    msg_success "Wrote $CAP_DIR/memory-cap.conf (6G per-pane memory cap)"

    systemctl --user daemon-reload
    systemctl --user enable --now tmux-main.service && \
      msg_success "tmux-main.service enabled + started" || \
      msg_warn "Failed to enable tmux-main.service (check 'systemctl --user status tmux-main')"

    # Enable linger so user services run without an active login (survive reboots)
    local TARGET_USER="${SUDO_USER:-$USER}"
    if loginctl show-user "$TARGET_USER" 2>/dev/null | grep -q "Linger=yes"; then
      msg_info "Linger already enabled for $TARGET_USER."
    else
      sudo loginctl enable-linger "$TARGET_USER" && \
        msg_success "Linger enabled for $TARGET_USER (user services run at boot)." || \
        msg_warn "Failed to enable linger."
    fi

    msg_info "Usage:"
    echo "  SSH login:     session picker shows on connect (attach existing / new / plain shell)"
    echo "  Detach:        Ctrl-a d               (keeps session alive — prefix is Ctrl-a)"
    echo "  Switch:        Ctrl-a s               (visual session picker inside tmux)"
    echo "  List:          tmux ls"
    echo "  Attach:        tmux a -t <name>"
    echo "  New session:   tmux new -s <name>"
    echo "  Kill session:  tmux kill-session -t <name>"
  }

  configure_passwordless_sudo() {
    msg_header "Configuring Passwordless Sudo"

    if [ "$EUID" -eq 0 ]; then
      msg_warn "Running as root — passwordless sudo not applicable. Skipping."
      return 0
    fi

    if ! command -v sudo &> /dev/null; then
      msg_error "sudo not installed. Skipping."
      return 1
    fi

    local TARGET_USER="${SUDO_USER:-$USER}"
    local SUDOERS_FILE="/etc/sudoers.d/90-${TARGET_USER}-nopasswd"
    local SUDOERS_LINE="${TARGET_USER} ALL=(ALL:ALL) NOPASSWD:ALL"

    if sudo test -f "$SUDOERS_FILE" && sudo grep -qxF "$SUDOERS_LINE" "$SUDOERS_FILE"; then
      msg_info "Passwordless sudo already configured for ${TARGET_USER}."
      return 0
    fi

    msg_warn "About to grant ${TARGET_USER} passwordless sudo (NOPASSWD: ALL)."
    msg_warn "This means anyone with shell access as ${TARGET_USER} gets full root."
    echo -ne "${YELLOW}Proceed? [y/N]: ${NC}"
    read -r REPLY
    if [[ ! "$REPLY" =~ ^[Yy]$ ]]; then
      msg_info "Skipping passwordless sudo."
      return 0
    fi

    # Write via a tmpfile + visudo -cf so we never install a broken sudoers entry
    local TMP_SUDOERS
    TMP_SUDOERS="$(mktemp)"
    printf '%s\n' "$SUDOERS_LINE" > "$TMP_SUDOERS"

    if sudo visudo -cf "$TMP_SUDOERS" > /dev/null; then
      sudo install -m 0440 -o root -g root "$TMP_SUDOERS" "$SUDOERS_FILE"
      rm -f "$TMP_SUDOERS"
      msg_success "Passwordless sudo enabled for ${TARGET_USER} (${SUDOERS_FILE})."
    else
      rm -f "$TMP_SUDOERS"
      msg_error "visudo validation failed. Sudoers not modified."
      return 1
    fi
  }

  install_github_cli() {
    msg_header "Installing GitHub CLI"

    if command -v gh &> /dev/null; then
      msg_info "GitHub CLI already installed: $(gh --version | head -1)"
      return 0
    fi

    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      msg_info "Adding GitHub CLI repository..."
      sudo mkdir -p -m 755 /etc/apt/keyrings
      wget -qO- https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null
      sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
      echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null
      sudo apt-get update
      sudo apt-get install -y gh
    elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      sudo pacman -S --noconfirm --needed github-cli
    elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
      sudo dnf install -y gh
    else
      msg_error "Unsupported OS for GitHub CLI auto-install"
      return 1
    fi

    if command -v gh &> /dev/null; then
      msg_success "GitHub CLI installed: $(gh --version | head -1)"
    else
      msg_error "GitHub CLI installation failed"
      return 1
    fi
  }

  # A token from an earlier `gh auth login` may lack admin:public_key; that failure used
  # to read as "may already exist (OK)" while no key was uploaded. A key already on this
  # account is a success for gh; "already in use" means another account holds it.
  upload_ssh_key() {
    local err
    if err="$(gh ssh-key add "$1" -t "$2" 2>&1)"; then
      msg_success "SSH key is on GitHub"
    else
      msg_warn "SSH key NOT uploaded: ${err%%$'\n'*}"
      msg_warn "Run: gh auth refresh -h github.com -s admin:public_key && gh ssh-key add $1"
    fi
  }

  setup_github_ssh() {
    msg_header "Setting up GitHub SSH Key"
    
    local SSH_KEY="$HOME/.ssh/id_ed25519"
    local GIT_EMAIL=$(git config --global user.email 2>/dev/null)
    GIT_EMAIL=${GIT_EMAIL:-"email@example.com"}
    local NEED_KEY_UPLOAD=true

    if [ -f "$SSH_KEY" ]; then
      msg_info "SSH key already exists at $SSH_KEY"
      echo -ne "${YELLOW}Is this key already added to your GitHub account? [y/N]: ${NC}"
      read -r REPLY
      if [[ "$REPLY" =~ ^[Yy]$ ]]; then
        NEED_KEY_UPLOAD=false
        msg_info "Skipping SSH key upload"
      fi
    else
      msg_info "Generating new ed25519 SSH key..."
      mkdir -p "$HOME/.ssh"
      ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$SSH_KEY" -N ""
      msg_success "SSH key generated"
    fi
    
    msg_info "Configuring SSH for GitHub..."
    mkdir -p "$HOME/.ssh"
    if ! grep -q "Host \*" "$HOME/.ssh/config" 2>/dev/null; then
      cat >> "$HOME/.ssh/config" << 'EOF'

Host *
    AddKeysToAgent yes
    ServerAliveInterval 60
    ServerAliveCountMax 3
EOF
      msg_success "SSH global defaults added"
    fi
    if ! grep -q "Host github.com" "$HOME/.ssh/config" 2>/dev/null; then
      cat >> "$HOME/.ssh/config" << 'EOF'

Host github.com
    HostName github.com
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes

Host ssh.github.com
    HostName ssh.github.com
    Port 443
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
      msg_success "GitHub SSH host configured"
    else
      msg_info "GitHub host already configured in SSH config"
    fi
    chmod 600 "$HOME/.ssh/config"
    
    msg_info "Switching git remotes to SSH..."
    if [ -d "$REPO_DIR/.git" ]; then
      cd "$REPO_DIR" || exit 1
      local REMOTE_URL=$(git remote get-url origin 2>/dev/null)
      if [[ "$REMOTE_URL" == https://github.com/* ]]; then
        local REPO_PATH="${REMOTE_URL#https://github.com/}"
        git remote set-url origin "git@github.com:$REPO_PATH"
        msg_success "Switched to SSH: git@github.com:$REPO_PATH"
      elif [[ "$REMOTE_URL" == git@github.com:* ]]; then
        msg_info "Remote already using SSH"
      fi
    fi
    
    msg_info "Copying SSH key to root..."
    sudo mkdir -p /root/.ssh
    sudo cp "$SSH_KEY" /root/.ssh/id_ed25519
    sudo cp "$SSH_KEY.pub" /root/.ssh/id_ed25519.pub
    sudo chmod 600 /root/.ssh/id_ed25519
    sudo chmod 644 /root/.ssh/id_ed25519.pub
    
    if ! sudo grep -q "Host \*" /root/.ssh/config 2>/dev/null; then
      sudo tee -a /root/.ssh/config > /dev/null << 'EOF'

Host *
    AddKeysToAgent yes
    ServerAliveInterval 60
    ServerAliveCountMax 3
EOF
    fi
    if ! sudo grep -q "Host github.com" /root/.ssh/config 2>/dev/null; then
      sudo tee -a /root/.ssh/config > /dev/null << 'EOF'

Host github.com
    HostName github.com
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes

Host ssh.github.com
    HostName ssh.github.com
    Port 443
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
    fi
    sudo chmod 600 /root/.ssh/config
    msg_success "SSH key and config copied to /root/.ssh/"
    
    # Install and configure GitHub CLI
    install_github_cli

    local GH_AUTHENTICATED=false
    if command -v gh &> /dev/null; then
      if gh auth status &> /dev/null; then
        msg_info "GitHub CLI already authenticated"
        GH_AUTHENTICATED=true
      else
        echo ""
        msg_warn "A browser will open (or you'll get a device code for github.com/login/device)"
        echo ""
        if gh auth login -p ssh -h github.com; then
          msg_success "GitHub CLI authenticated"
          gh config set git_protocol ssh -h github.com
          GH_AUTHENTICATED=true
        else
          msg_warn "Auth skipped. Run later: gh auth login"
        fi
      fi

      # Upload SSH key if authenticated and needed
      if $GH_AUTHENTICATED && $NEED_KEY_UPLOAD && [ -f "$SSH_KEY.pub" ]; then
        local KEY_TITLE="$(hostname)-$(date +%Y%m%d)"
        msg_info "Uploading SSH key to GitHub as '$KEY_TITLE'..."
        upload_ssh_key "$SSH_KEY.pub" "$KEY_TITLE"
      fi
    fi

    # Fallback: show key for manual upload if gh auth unavailable and upload needed
    if ! $GH_AUTHENTICATED && $NEED_KEY_UPLOAD; then
      SSH_PUBLIC_KEY=$(cat "$SSH_KEY.pub")
      echo ""
      echo -e "${CYAN}=== GitHub SSH Key ===${NC}"
      echo -e "${YELLOW}Upload this public key to:${NC} https://github.com/settings/keys"
      echo ""
      echo -e "${GREEN}$SSH_PUBLIC_KEY${NC}"
      echo ""
    fi
    echo -e "${YELLOW}Test connection with:${NC} ssh -T git@github.com"
    echo ""
  }

  install_node_env() {
    msg_header "Installing Node.js Environment (NVM, Node LTS, pnpm)"
    
    # Clean up conflicting npm config
    if [ -f "$HOME/.npmrc" ]; then
        msg_warn "Backing up existing .npmrc to .npmrc.bak (incompatible with NVM)"
        mv "$HOME/.npmrc" "$HOME/.npmrc.bak"
    fi

    # Install NVM
    msg_info "Installing NVM..."
    curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.4/install.sh | bash
    
    # Load NVM for current session
    export NVM_DIR="$HOME/.nvm"
    [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"

    # Install Node LTS
    msg_info "Installing Node LTS..."
    nvm install --lts
    nvm use --lts

    # Enable pnpm with suppressed prompts
    msg_info "Enabling pnpm..."
    export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
    corepack enable pnpm

    # Set up pnpm environment for this session
    export PNPM_HOME="$HOME/.local/share/pnpm"
    export PATH="$PNPM_HOME:$PATH"
    mkdir -p "$PNPM_HOME"

    msg_success "Node environment ready."
  }

  # --- PYTHON ENVIRONMENT (pyenv, Python latest, common pip packages) ---

  # Make $1 the default Python and keep every version that was already on the global
  # list after it (at most three entries in all). WHY: a pyenv shim resolves only
  # through the versions on the global list. When the default moved to a version that
  # did not hold the pip tools (ruff, pytest, black), their shims stayed on disk and
  # failed in every agent shell with "pyenv: ruff: command not found" (Codex lanes,
  # 2026-11: ruff in 3.14.7, global 3.14.5). Versions that are not installed any more
  # are dropped, because `pyenv global` refuses a list that names one.
  pyenv_set_global() {
    local latest="$1" version
    local -a keep=("$latest")
    while IFS= read -r version; do
      [[ -n "$version" && "$version" != "system" && "$version" != "$latest" ]] || continue
      pyenv versions --bare | grep -qxF "$version" || continue
      keep+=("$version")
    done < <(pyenv global 2>/dev/null)
    pyenv global "${keep[@]:0:3}"
  }

  install_python_env() {
    msg_header "Installing Python Environment (pyenv, Python, pip packages)"

    # Install pyenv build dependencies (OS-specific)
    msg_info "Installing pyenv build dependencies..."
    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      sudo apt-get install -y make build-essential libssl-dev zlib1g-dev \
        libbz2-dev libreadline-dev libsqlite3-dev llvm libncursesw5-dev \
        xz-utils tk-dev libxml2-dev libxmlsec1-dev libffi-dev liblzma-dev
    elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      sudo pacman -S --noconfirm --needed base-devel openssl zlib bzip2 \
        readline sqlite llvm ncurses xz tk libxml2 xmlsec libffi
    elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
      sudo dnf install -y make gcc zlib-devel bzip2 bzip2-devel \
        readline-devel sqlite sqlite-devel openssl-devel tk-devel \
        libffi-devel xz-devel libuuid-devel gdbm-libs
    fi

    # Install pyenv via official installer
    if [ -d "$HOME/.pyenv" ]; then
      msg_info "pyenv already installed; updating..."
      cd "$HOME/.pyenv" && git pull -q && cd "$REPO_DIR"
    else
      msg_info "Installing pyenv..."
      curl -fsSL https://pyenv.run | bash
    fi

    # Load pyenv for current session
    export PYENV_ROOT="$HOME/.pyenv"
    export PATH="$PYENV_ROOT/bin:$PATH"
    eval "$(pyenv init -)"
    eval "$(pyenv virtualenv-init -)" 2>/dev/null || true

    # Install latest stable Python 3
    local LATEST_PY
    LATEST_PY=$(pyenv install --list | grep -E '^\s+3\.[0-9]+\.[0-9]+$' | tr -d ' ' | sort -V | tail -1)
    if pyenv versions --bare | grep -qF "$LATEST_PY"; then
      msg_info "Python $LATEST_PY already installed"
    else
      msg_info "Installing Python $LATEST_PY (this takes a few minutes)..."
      pyenv install "$LATEST_PY"
    fi
    pyenv_set_global "$LATEST_PY"

    # Upgrade pip, setuptools, wheel
    msg_info "Upgrading pip, setuptools, wheel..."
    pip install --upgrade pip setuptools wheel

    # Minimal globals: tools you want available everywhere. Project libraries
    # belong in per-project virtualenvs (poetry/uv/pyenv-virtualenv) — not here.
    msg_info "Installing core Python tools (lint/format/test/env management)..."
    pip install --upgrade \
      pipx \
      poetry \
      virtualenv \
      pre-commit \
      black \
      ruff \
      mypy \
      isort \
      pytest \
      pytest-cov \
      pytest-asyncio \
      ipython \
      requests \
      httpx \
      rich \
      typer \
      click \
      python-dotenv \
      pyyaml

    # uv: the msg-read helper (scripts/.local/bin) runs extract-msg through `uv run`, and
    # agents use it for any one-off Python dependency instead of building a venv. The
    # standalone installer drops uv and uvx in ~/.local/bin; UV_NO_MODIFY_PATH keeps it
    # from editing shell rc files, which this repo owns. A failure is a warning, not a
    # stop: nothing else in this step needs uv. Unpinned vendor installer, like the
    # Claude Code and OpenCode installers (see the supply chain note in README.md).
    if command -v uv >/dev/null 2>&1; then
      msg_info "uv already installed: $(uv --version 2>/dev/null)"
    else
      msg_info "Installing uv (standalone installer)..."
      # The pipeline's status is sh's, so a failed download would look like success:
      # judge by the binary instead.
      curl -LsSf https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 sh
      if [ -x "$HOME/.local/bin/uv" ]; then
        msg_success "uv installed in ~/.local/bin"
      else
        msg_warn "uv install failed; msg-read and 'uv run' will not work until it is installed."
      fi
    fi

    # Heavier optional groups via pipx (isolated, on-demand). Only the CLI
    # tools — libraries still belong in project venvs.
    msg_info "Installing CLI apps via pipx (isolated)..."
    pipx ensurepath >/dev/null 2>&1 || true
    for app in jupyter pylint; do
      if ! pipx list --short 2>/dev/null | grep -q "^$app "; then
        pipx install "$app" 2>&1 | tail -1
      fi
    done

    # Optional bundles — opt-in via whiptail. Each one installs into the
    # global pyenv. Project work should still use venvs; these are for ad-hoc
    # REPL / scratch use.
    if command -v whiptail >/dev/null 2>&1; then
      local PY_CHOICES
      PY_CHOICES=$(whiptail --title "Optional Python Package Bundles" --checklist \
        "Pick global bundles to install (cancel to skip — recommended)." 18 78 6 \
        "DATA"    "numpy, pandas, matplotlib, seaborn, scipy, scikit-learn, pillow" OFF \
        "WEB"     "flask, fastapi, uvicorn, django, jinja2, gunicorn, pydantic" OFF \
        "DB"      "sqlalchemy, alembic, psycopg2-binary, pymongo, redis, celery" OFF \
        "SCRAPE"  "beautifulsoup4, lxml, scrapy, selenium" OFF \
        "CLOUD"   "boto3, google-cloud-storage, azure-identity, docker, kubernetes, ansible-core" OFF \
        "CRYPTO"  "cryptography, pyopenssl, bcrypt, passlib, pyjwt, paramiko, fabric" OFF \
        3>&1 1>&2 2>&3) || PY_CHOICES=""

      if [[ "$PY_CHOICES" == *"DATA"* ]]; then
        msg_info "Installing DATA bundle..."
        pip install --upgrade numpy pandas matplotlib seaborn scipy scikit-learn pillow
      fi
      if [[ "$PY_CHOICES" == *"WEB"* ]]; then
        msg_info "Installing WEB bundle..."
        pip install --upgrade flask fastapi uvicorn django jinja2 gunicorn pydantic python-multipart websockets
      fi
      if [[ "$PY_CHOICES" == *"DB"* ]]; then
        msg_info "Installing DB bundle..."
        pip install --upgrade sqlalchemy alembic psycopg2-binary pymongo redis celery pika
      fi
      if [[ "$PY_CHOICES" == *"SCRAPE"* ]]; then
        msg_info "Installing SCRAPE bundle..."
        pip install --upgrade beautifulsoup4 lxml scrapy selenium
      fi
      if [[ "$PY_CHOICES" == *"CLOUD"* ]]; then
        msg_info "Installing CLOUD bundle..."
        pip install --upgrade boto3 google-cloud-storage azure-identity docker kubernetes ansible-core
      fi
      if [[ "$PY_CHOICES" == *"CRYPTO"* ]]; then
        msg_info "Installing CRYPTO bundle..."
        pip install --upgrade cryptography pyopenssl bcrypt passlib pyjwt paramiko fabric
      fi
    fi

    msg_success "Python environment ready: $(python --version), pip $(pip --version | awk '{print $2}')"
  }

  # --- AI CLI TOOLS (Claude Code, OpenCode) via official vendor installers ---
  # Runs unconditionally — installers are fast and self-updating. Handles legacy
  # pnpm/npm/nvm shim cleanup so old versions don't shadow the native binaries.

  install_ai_tools() {
    msg_header "Installing AI CLIs (Claude Code, OpenCode)"

    # Silent cleanup — pnpm/npm print ERR_PNPM_CANNOT_REMOVE_MISSING_DEPS on stderr
    # before returning non-zero when the packages aren't installed. Suppress both.
    if command -v pnpm &> /dev/null; then
      pnpm remove -g @anthropic-ai/claude-code opencode-ai @google/gemini-cli >/dev/null 2>&1 || true
    fi
    if command -v npm &> /dev/null; then
      npm uninstall -g @anthropic-ai/claude-code opencode-ai @google/gemini-cli >/dev/null 2>&1 || true
    fi

    local pnpm_home="${PNPM_HOME:-$HOME/.local/share/pnpm}"
    for shim in claude opencode gemini; do
      if [ -e "$pnpm_home/$shim" ] || [ -L "$pnpm_home/$shim" ]; then
        rm -f "$pnpm_home/$shim"
      fi
    done

    if [ -d "$HOME/.nvm/versions/node" ]; then
      find "$HOME/.nvm/versions/node" -maxdepth 3 \( -name claude -o -name opencode -o -name gemini \) -delete 2>/dev/null || true
    fi

    if command -v npm &> /dev/null; then
      local npm_prefix
      npm_prefix="$(npm config get prefix 2>/dev/null)"
      if [ -n "$npm_prefix" ] && [ -d "$npm_prefix/bin" ]; then
        for shim in claude opencode gemini; do
          if [ -e "$npm_prefix/bin/$shim" ] || [ -L "$npm_prefix/bin/$shim" ]; then
            rm -f "$npm_prefix/bin/$shim"
          fi
        done
      fi
    fi

    if [ -e "$HOME/.gemini" ] || [ -L "$HOME/.gemini" ]; then
      msg_warn "Removing deprecated ~/.gemini..."
      rm -rf "$HOME/.gemini"
    fi

    if [ -x "$HOME/.local/bin/claude" ]; then
      msg_info "Claude Code already present; refreshing via installer..."
    else
      msg_info "Installing Claude Code..."
    fi
    curl -fsSL https://claude.ai/install.sh | bash

    if [ -x "$HOME/.opencode/bin/opencode" ]; then
      msg_info "OpenCode already present; refreshing via installer..."
    else
      msg_info "Installing OpenCode..."
    fi
    curl -fsSL https://opencode.ai/install | bash

    export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"

    msg_success "AI CLIs installed: $(command -v claude 2>/dev/null || echo claude-missing), $(command -v opencode 2>/dev/null || echo opencode-missing)"
  }

  # --- SHELL ENVIRONMENT ---

  setup_shell_env() {
    msg_header "Setting up Shell Environment (Zsh, OMZ, OMP, TPM)"
    
    # Ensure dependencies are present if BASE was skipped
    if ! command -v zsh &> /dev/null || ! command -v unzip &> /dev/null; then
        msg_info "Installing missing dependencies (zsh/unzip)..."
        if [ -f /etc/debian_version ]; then
            sudo apt-get update && sudo apt-get install -y zsh unzip
        elif [ -f /etc/arch-release ]; then
            sudo pacman -S --noconfirm zsh unzip
        elif [ -f /etc/redhat-release ]; then
            sudo dnf install -y zsh unzip
        fi
    fi
    
    if [ ! -d "$HOME/.oh-my-zsh" ]; then
      msg_info "Installing Oh My Zsh..."
      sh -c "$(curl -fsSL https://raw.github.com/ohmyzsh/ohmyzsh/master/tools/install.sh) --unattended"
    fi

    local ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

    # OMZ custom plugins (third-party — git/sudo/docker/etc. are builtins, no clone needed)
    declare -A OMZ_PLUGINS=(
      [zsh-autosuggestions]="https://github.com/zsh-users/zsh-autosuggestions"
      [zsh-syntax-highlighting]="https://github.com/zsh-users/zsh-syntax-highlighting"
      [zsh-completions]="https://github.com/zsh-users/zsh-completions"
      [fzf-tab]="https://github.com/Aloxaf/fzf-tab"
    )
    for plugin in "${!OMZ_PLUGINS[@]}"; do
      if [ ! -d "$ZSH_CUSTOM/plugins/$plugin" ]; then
        msg_info "Installing OMZ plugin: $plugin"
        git clone --depth 1 "${OMZ_PLUGINS[$plugin]}" "$ZSH_CUSTOM/plugins/$plugin" -q
      fi
    done

    if ! command -v oh-my-posh &> /dev/null; then
      msg_info "Installing Oh My Posh..."
      mkdir -p "$HOME/.local/bin"
      curl -s https://ohmyposh.dev/install.sh | bash -s -- -d "$HOME/.local/bin"
      export PATH=$PATH:$HOME/.local/bin
    fi

    # Ensure catppuccin_mocha theme cached locally (OMP init falls back here if repo copy missing)
    local OMP_CACHE_DIR="$HOME/.cache/oh-my-posh/themes"
    mkdir -p "$OMP_CACHE_DIR"
    if [ ! -f "$OMP_CACHE_DIR/catppuccin_mocha.omp.json" ]; then
      msg_info "Downloading catppuccin_mocha OMP theme..."
      curl -fsSL https://raw.githubusercontent.com/JanDeDobbeleer/oh-my-posh/main/themes/catppuccin_mocha.omp.json \
        -o "$OMP_CACHE_DIR/catppuccin_mocha.omp.json" || msg_warn "Theme download failed (will fall back to stowed copy)."
    fi

    if [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
      msg_info "Cloning Tmux Plugin Manager..."
      git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm" -q
    fi

    if [ -f "$HOME/.zshrc" ] && [ ! -L "$HOME/.zshrc" ]; then
      msg_warn "Backing up existing .zshrc..."
      mv "$HOME/.zshrc" "$HOME/.zshrc.bak"
    fi

    # Ensure zsh is in allowed shells. Autodetect path; require non-empty
    # to avoid `grep -q ""` always-matches when zsh install silently failed.
    local ZSH_BIN
    ZSH_BIN="$(command -v zsh)"
    if [[ -z "$ZSH_BIN" ]]; then
      msg_warn "zsh not on PATH — skipping chsh"
    else
      if ! grep -qxF "$ZSH_BIN" /etc/shells; then
        echo "$ZSH_BIN" | sudo tee -a /etc/shells >/dev/null
      fi
      sudo chsh -s "$ZSH_BIN" "$USER"
      msg_success "Shell environment configured ($ZSH_BIN)."
    fi
  }

  # --- STOW DEPLOYMENT ---
  # Ensures a completely clean slate before stowing each package.
  # Handles: previous stow deployments, stale/broken symlinks, real file conflicts.

  unstow_package() {
    # Phase 1: Remove any existing stow symlinks for this package
    local pkg="$1"
    msg_info "Unstowing previous deployment of '$pkg'..."
    stow -D -t "$HOME" "$pkg" 2>/dev/null || true
  }

  clean_stale_symlinks() {
    # Phase 2: Remove broken or stale symlinks at target paths
    local pkg_dir="$REPO_DIR/$1"
    local target_dir="$HOME"

    find "$pkg_dir" -type f | while read -r src_file; do
        local rel_path="${src_file#$pkg_dir/}"
        local dest_file="$target_dir/$rel_path"

        if [ -L "$dest_file" ]; then
            # Remove any symlink (broken or pointing elsewhere)
            local link_target
            link_target="$(readlink -f "$dest_file" 2>/dev/null || echo "")"
            if [ ! -e "$dest_file" ] || [ "$link_target" != "$(readlink -f "$src_file")" ]; then
                msg_warn "Removing stale symlink: $dest_file"
                rm -f "$dest_file"
            fi
        fi
    done
  }

  backup_real_files() {
    # Phase 3: Back up any real (non-symlink) files that would conflict
    local pkg_dir="$REPO_DIR/$1"
    local target_dir="$HOME"
    local timestamp
    timestamp="$(date +%Y%m%d_%H%M%S)"

    find "$pkg_dir" -type f | while read -r src_file; do
        local rel_path="${src_file#$pkg_dir/}"
        local dest_file="$target_dir/$rel_path"

        if [ -e "$dest_file" ] && [ ! -L "$dest_file" ]; then
            local backup_file="${dest_file}.backup_${timestamp}"
            msg_warn "Backing up real file: $dest_file -> $backup_file"
            mv "$dest_file" "$backup_file"
        fi
    done
  }

  ensure_target_dirs() {
    # Phase 4: Pre-create parent directories so stow doesn't have to fold trees
    # through directories that contain non-stow files (prevents tree folding conflicts)
    local pkg_dir="$REPO_DIR/$1"
    local target_dir="$HOME"

    # -mindepth 1 skips the package root; otherwise the first find entry equals
    # $pkg_dir exactly, the "${src_dir#$pkg_dir/}" prefix strip (with trailing /)
    # leaves it unchanged, and mkdir -p "$HOME/$abs_path" creates a phantom tree.
    find "$pkg_dir" -mindepth 1 -type d | while read -r src_dir; do
        local rel_path="${src_dir#$pkg_dir/}"
        if [ -n "$rel_path" ]; then
            mkdir -p "$target_dir/$rel_path"
        fi
    done
  }

  deploy_stow() {
    msg_header "Deploying Dotfiles (GNU Stow)"
    cd "$REPO_DIR" || exit 1
    
    # Ensure stow is installed
    if ! command -v stow &> /dev/null; then
        msg_warn "Stow not found. Installing..."
        if [ -f /etc/debian_version ]; then
            sudo apt-get update && sudo apt-get install -y stow
        elif [ -f /etc/arch-release ]; then
            sudo pacman -S --noconfirm stow
        elif [ -f /etc/redhat-release ]; then
            sudo dnf install -y stow
        fi
    fi

    if [ -d "$REPO_DIR/scripts/.local/bin" ]; then
      chmod -R +x "$REPO_DIR/scripts/.local/bin/"
    fi

    # NOTE: claude/ is excluded from stow — uses absolute symlinks instead (see deploy_claude_config)
    # Stow's relative symlinks break through chained symlinks (user -> root sharing via AI_DIRS)
    local PACKAGES=("${STOW_PACKAGES[@]}")

    for pkg in "${PACKAGES[@]}"; do
      if [ -d "$pkg" ]; then
        # Full 4-phase conflict resolution
        unstow_package "$pkg"
        clean_stale_symlinks "$pkg"
        backup_real_files "$pkg"
        ensure_target_dirs "$pkg"

        if stow -v -t "$HOME" "$pkg" 2>&1; then
            msg_success "Stowed: $pkg"
        else
            msg_error "Failed to stow: $pkg"
        fi
      else
        msg_warn "Directory '$pkg' missing. Skipping."
      fi
    done

    msg_success "All dotfiles deployed. Repository is the source of truth."
  }

  # --- CLAUDE CODE CONFIG (absolute symlinks — stow's relative links break through chained symlinks) ---

  deploy_claude_config() {
    msg_header "Deploying Claude Code Config"
    local CLAUDE_DIR="$HOME/.claude"
    local SOURCE_DIR="$REPO_DIR/claude/.claude"

    if [ ! -d "$SOURCE_DIR" ]; then
      msg_warn "claude/.claude/ not found in repo. Skipping."
      return
    fi

    mkdir -p "$CLAUDE_DIR"

    for file in "$SOURCE_DIR"/*; do
      local filename
      filename="$(basename "$file")"
      local target="$CLAUDE_DIR/$filename"
      local source="$SOURCE_DIR/$filename"

      if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$(readlink -f "$source")" ]; then
        msg_info "Already linked: $target"
        continue
      fi

      # Backup existing real files (not symlinks)
      if [ -f "$target" ] && [ ! -L "$target" ]; then
        local backup="${target}.backup_$(date +%Y%m%d_%H%M%S)"
        mv "$target" "$backup"
        msg_warn "Backed up existing $filename to $backup"
      fi

      # Remove stale symlink if present
      [ -L "$target" ] && rm "$target"

      ln -s "$source" "$target"
      msg_success "Linked: $target -> $source"
    done

    # A file removed from claude/.claude (rtk-hook.sh, retired 2026-11-04) would
    # leave its link here dangling; remove only dangling links into this folder.
    local link
    for link in "$CLAUDE_DIR"/*; do
      [ -L "$link" ] && [ ! -e "$link" ] || continue
      case "$(readlink "$link")" in
        "$SOURCE_DIR"/*)
          if rm -f "$link"; then msg_info "Removed stale link: $link"
          else msg_warn "Could not remove stale link: $link"; fi ;;
      esac
    done

    # Skills + commands symlinks are owned by the harness's Stage 2
    # deployer (~/COWORK or ~/OPS .claude-config/deploy.sh), NOT this
    # function. Stage 1's job here is strictly Level 1 files (CLAUDE.md,
    # settings.json, statusline.sh). See the harness DEPLOYMENT.md.
  }

  # --- CLAUDE CODE PLUGINS: retirement (runs after config so settings.json exists) ---
  # Operator ruling 2026-08-31: the caveman + ponytail modes are merged into the
  # harness operating model (the harness core that ~/.claude/CLAUDE.md imports,
  # which main sessions and lanes both load, plus the umbrella-operating-model
  # skill), so the plugins are retired.
  # This function used to INSTALL them; it now UNINSTALLS any left on an
  # already-provisioned host, and is a no-op once they are gone (idempotent).

  retire_claude_plugins() {
    local plg plugin_output marketplace_output
    if ! command -v claude &> /dev/null; then
      msg_warn "Claude CLI not found in PATH. Skipping caveman/ponytail plugin retirement."
      return
    fi

    msg_header "Retiring caveman + ponytail plugins"

    for plg in caveman ponytail; do
      if plugin_output=$(claude plugin uninstall "${plg}@${plg}" 2>&1); then
        msg_success "Removed retired plugin: ${plg}"
      else
        msg_warn "Plugin retirement (${plg}): ${plugin_output}"
      fi
      # Let the CLI own profile selection and cleanup. Deleting ~/.claude paths
      # after a failed command can break a still-registered or different profile.
      if marketplace_output=$(claude plugin marketplace remove "$plg" 2>&1); then
        msg_success "Removed retired marketplace: ${plg}"
      else
        msg_warn "Marketplace retirement (${plg}): ${marketplace_output}"
      fi
    done
  }

  # --- AI HARNESS: COWORK (private) / OPS (public template) ---
  # Access-based detection: if the authenticated gh user can see the
  # operator's private Exploitacious/COWORK, that's the harness. Everyone
  # else gets OPS — the public template (github.com/Exploitacious/OPS) —
  # via their OWN private copy of it. Repo access IS the identity check;
  # no usernames hardcoded.

  ensure_git_identity() {
    # The harness's core value (git-synced memory + daily backup) needs a
    # commit identity. The bootstrap preamble prompts for one, but a local
    # re-run or a manually-cloned setup can reach here without it — so make
    # the harness path self-sufficient. Defaults derive from the gh account;
    # email defaults to GitHub's noreply form so no real address is required.
    local n e ghlogin ghname ghid def_email
    n=$(git config --global user.name 2>/dev/null)
    e=$(git config --global user.email 2>/dev/null)
    if [ -n "$n" ] && [ -n "$e" ]; then
      return 0
    fi
    msg_warn "Git commit identity is not fully set — the harness needs it to sync memory."
    ghlogin=$(gh api user -q .login 2>/dev/null)
    ghname=$(gh api user -q '.name // .login' 2>/dev/null)
    ghid=$(gh api user -q .id 2>/dev/null)
    if [ -n "$ghid" ] && [ -n "$ghlogin" ]; then
      def_email="${ghid}+${ghlogin}@users.noreply.github.com"
    fi
    if [ -z "$n" ]; then
      read -r -p "Git user name [${ghname}]: " n
      n=${n:-$ghname}
    fi
    if [ -z "$e" ]; then
      read -r -p "Git email [${def_email}]: " e
      e=${e:-$def_email}
    fi
    if [ -n "$n" ] && [ -n "$e" ]; then
      git config --global user.name "$n"
      git config --global user.email "$e"
      msg_success "Git identity set: $n <$e>"
    else
      msg_warn "Git identity still unset — set it before committing (git config --global user.name/email)."
    fi
  }

  detect_harness_access() {
    # Classify the operator-vs-public decision robustly. A bare
    # `gh repo view COWORK` failure conflates two very different cases:
    #   - genuine no-access (404)         -> the user should get OPS
    #   - transient error (net/rate/auth) -> we must NOT guess
    # A control probe against the always-visible account disambiguates: if
    # COWORK is invisible but `gh api user` works, gh is healthy and the user
    # simply lacks access (-> OPS, return 1); if the control ALSO fails, it's
    # transient (-> return 2 and the caller declines to guess).
    # Known limit: GitHub returns 404 (not 403) for a private repo the token
    # can't see, so a genuinely-no-access user and an operator whose token
    # merely lacks `repo` scope are indistinguishable here — both route to OPS.
    # SSHKEY's `gh auth login` grants `repo` scope, which is what avoids that.
    # return 0 = COWORK access, 1 = no access (OPS), 2 = indeterminate.
    if gh repo view Exploitacious/COWORK --json name >/dev/null 2>&1; then
      return 0
    fi
    if gh api user >/dev/null 2>&1; then
      return 1
    fi
    return 2
  }

  sync_harness_repo() {
    # Idempotent sync — handles dirty working trees by stashing local edits
    # with a labeled timestamp, pulling, then attempting to restore.
    # If restore conflicts, the stash stays in `git stash list` for manual
    # recovery and setup continues. Never destroys local work silently.
    local repo_dir="$1"
    msg_info "$(basename "$repo_dir") already cloned; syncing..."
    (
      cd "$repo_dir" || exit 1

      local stash_label=""
      # Detect modified-tracked OR staged-but-uncommitted changes.
      if ! git diff --quiet HEAD 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
        stash_label="setup-auto-$(date -u +%Y-%m-%dT%H-%M-%SZ)"
        msg_info "Uncommitted changes detected — stashing as '$stash_label'..."
        if ! git stash push -m "$stash_label" >/dev/null 2>&1; then
          msg_warn "git stash failed. Skipping sync. Inspect: cd $repo_dir && git status"
          exit 1
        fi
      fi

      if git pull --ff-only 2>/dev/null; then
        msg_success "Synced to origin."
      else
        msg_warn "git pull --ff-only failed (diverged history, detached HEAD, or remote config?). Continuing with local HEAD."
        msg_info "Inspect manually: cd $repo_dir && git status && git log --oneline -5"
      fi

      # Restore stash if we made one.
      if [ -n "$stash_label" ]; then
        local stash_ref
        stash_ref=$(git stash list 2>/dev/null | grep -F "$stash_label" | head -1 | sed -E 's/^([^:]+):.*/\1/')
        if [ -n "$stash_ref" ]; then
          if git stash pop "$stash_ref" >/dev/null 2>&1; then
            msg_success "Local changes restored from stash."
          else
            # Pop conflicted — leave the stash in place + tell user.
            msg_warn "Stash pop conflicted. Local changes preserved in stash '$stash_label'."
            msg_info "Recover with: cd $repo_dir && git stash list && git stash apply <stash@{N}>"
          fi
        fi
      fi
    )
  }

  acquire_ops_repo() {
    # Public path: the user needs their OWN PRIVATE copy of the OPS
    # template — the harness becomes their memory + context, so it must
    # never live in a public repo. Never fork (GitHub forks can't be made
    # private); create from template instead. TRYOUT is a read-only look.
    local harness_dir="$1"
    local gh_user choice name target attempt
    gh_user=$(gh api user -q .login 2>/dev/null)

    choice=$(whiptail --title "OPS AI Harness" --menu \
      "OPS becomes your personal memory + context — it must live in a PRIVATE repo you own.\nHow do you want to set it up?" 16 74 3 \
      "CREATE"   "Create my private copy from the template (recommended)" \
      "EXISTING" "Clone a private copy I already have" \
      "TRYOUT"   "Read-only look at the public template" 3>&1 1>&2 2>&3) || { msg_warn "OPS setup cancelled."; return 1; }

    case "$choice" in
      CREATE)
        name=$(whiptail --title "OPS AI Harness" --inputbox \
          "Name for your private harness repo:" 10 60 "OPS" 3>&1 1>&2 2>&3) || return 1
        target="${gh_user}/${name}"
        # If the repo already exists on the account, don't hard-fail on
        # create — offer to clone the existing copy instead.
        if gh repo view "$target" --json name >/dev/null 2>&1; then
          if whiptail --title "OPS AI Harness" --yesno \
            "${target} already exists on your account.\nClone that copy instead of creating a new one?" 10 68 3>&1 1>&2 2>&3; then
            # Clear any leftover dir first — this path is reached precisely
            # when ~/OPS exists without a .git (interrupted prior run), and
            # git clone refuses a non-empty target.
            rm -rf "$harness_dir"
            if ! gh repo clone "$target" "$harness_dir"; then
              msg_error "Clone failed. Verify the repo name and gh auth."
              return 1
            fi
            msg_success "Cloned existing $target -> $harness_dir"
            return 0
          else
            msg_warn "Pick a different name and re-run CREATE, or choose EXISTING."
            return 1
          fi
        fi
        msg_info "Creating ${target} (private) from template Exploitacious/OPS..."
        if ! gh repo create "$name" --template Exploitacious/OPS --private >/dev/null; then
          msg_error "Repo creation failed. Check: gh auth status (needs repo scope)."
          return 1
        fi
        # Template generation is async on GitHub's side — retry the clone
        # until content lands (BOOTSTRAP.md is the sentinel file).
        for attempt in 1 2 3 4 5; do
          rm -rf "$harness_dir"
          if gh repo clone "$target" "$harness_dir" -- --quiet 2>/dev/null && [ -f "$harness_dir/BOOTSTRAP.md" ]; then
            break
          fi
          msg_info "Waiting for GitHub to generate the repo (attempt $attempt/5)..."
          sleep 4
        done
        if [ ! -f "$harness_dir/BOOTSTRAP.md" ]; then
          msg_error "Clone came up empty. Run manually: gh repo clone $target $harness_dir"
          return 1
        fi
        msg_success "Private harness created + cloned: $target -> $harness_dir"
        ;;
      EXISTING)
        target=$(whiptail --title "OPS AI Harness" --inputbox \
          "owner/repo of your private harness copy:" 10 60 "${gh_user}/OPS" 3>&1 1>&2 2>&3) || return 1
        if ! gh repo clone "$target" "$harness_dir"; then
          msg_error "Clone failed. Verify the repo name and gh auth."
          return 1
        fi
        msg_success "Cloned $target -> $harness_dir"
        ;;
      TRYOUT)
        if ! git clone --depth 1 https://github.com/Exploitacious/OPS "$harness_dir"; then
          msg_error "Clone failed."
          return 1
        fi
        msg_warn "TRYOUT mode: this is the PUBLIC template. Don't do personal work in it —"
        msg_warn "re-run this option and CREATE a private copy when you adopt it."
        ;;
    esac
    return 0
  }

  setup_harness() {
    msg_header "Deploying AI Harness (COWORK / OPS)"

    if ! command -v gh &> /dev/null; then
      msg_warn "gh CLI not installed. Enable SSHKEY first. Skipping harness."
      return
    fi
    if ! gh auth status &> /dev/null; then
      msg_warn "gh CLI not authenticated. Re-run with SSHKEY enabled. Skipping harness."
      return
    fi

    local HARNESS_DIR access
    detect_harness_access; access=$?
    if [ "$access" -eq 2 ]; then
      # Couldn't reach GitHub to confirm access — retry once rather than
      # silently provisioning the wrong harness (e.g. OPS on the operator's
      # own box during a network blip / rate-limit).
      msg_warn "Couldn't confirm harness access (network/auth/rate-limit). Retrying in 4s..."
      sleep 4
      detect_harness_access; access=$?
    fi
    if [ "$access" -eq 2 ]; then
      msg_error "Could not reach GitHub to determine harness access after retry."
      msg_warn  "Skipping harness setup rather than guess. Re-run HARNESS once connectivity/auth is restored."
      return
    fi

    # access is 0 (COWORK) or 1 (OPS) — ensure a commit identity before the
    # harness starts git-syncing memory (matches the Windows-side ordering).
    ensure_git_identity

    case "$access" in
      0)
        # Operator machine: private COWORK access confirmed.
        HARNESS_DIR="$HOME/COWORK"
        if [ ! -d "$HARNESS_DIR/.git" ]; then
          msg_info "Cloning Exploitacious/COWORK to $HARNESS_DIR..."
          if gh repo clone Exploitacious/COWORK "$HARNESS_DIR"; then
            msg_success "COWORK cloned."
          else
            msg_error "COWORK clone failed. Verify gh auth covers private repos."
            return
          fi
        else
          sync_harness_repo "$HARNESS_DIR"
        fi
        ;;
      1)
        # No private access: public OPS template flow.
        HARNESS_DIR="$HOME/OPS"
        if [ -d "$HARNESS_DIR/.git" ]; then
          sync_harness_repo "$HARNESS_DIR"
        else
          acquire_ops_repo "$HARNESS_DIR" || return
        fi
        ;;
    esac

    # Stage 2 is gated on the harness's own deployer, not on a directory
    # inside it: the harness layout moves (its multi-agent directory was
    # renamed once and later retired), and this repo and the harness land
    # independently, so a directory gate would skip Stage 2 on every new
    # machine once that directory went away. .claude-config/deploy.sh is the
    # Stage 2 entry point in every harness version, before and after that
    # retirement.
    local DEPLOY_SCRIPT="$HARNESS_DIR/.claude-config/deploy.sh"
    if [ ! -f "$DEPLOY_SCRIPT" ]; then
      msg_warn "No Stage 2 deployer at $DEPLOY_SCRIPT in this $(basename "$HARNESS_DIR") branch. Skipping Stage 2."
      msg_warn "After fixing, run: bash $DEPLOY_SCRIPT"
      return
    fi

    # Legacy cleanup: earlier shellSetup versions wired the harness bin dir
    # (COWORK/AGENTS/bin) to PATH from this function; harness PATH wiring is
    # now owned by COWORK's deploy.sh. Strip any AGENTS/bin block we may have
    # left behind on this host so a migrating machine stops exporting it.
    local SHELLRC
    if [ -n "${ZSH_VERSION:-}" ] || [ -f "$HOME/.zshrc" ]; then
      SHELLRC="$HOME/.zshrc"
    else
      SHELLRC="$HOME/.bashrc"
    fi
    if grep -q 'COWORK/AGENTS/bin' "$SHELLRC" 2>/dev/null; then
      msg_info "Removing legacy COWORK/AGENTS/bin export from $SHELLRC"
      sed -i.bak \
        -e '/# --- COWORK Multi-Agent Coordination ---/{N;/COWORK\/AGENTS\/bin/d;}' \
        "$SHELLRC"
      rm -f "$SHELLRC.bak"
    fi

    # Hand off to the harness's own deploy script for Stage 2 setup.
    # deploy.sh is the single source of truth for everything
    # harness-internal: skill + commands symlinks
    # (~/.claude/skills/ → <harness>/SKILLS/), shell-rc seam wiring,
    # auto-memory init, daily backup cron entry, plugin install. See the
    # harness's DEPLOYMENT.md for the full procedure.
    msg_info "Invoking harness deploy.sh for Stage 2 setup..."
    if ! bash "$DEPLOY_SCRIPT"; then
      msg_error "Harness deploy.sh failed. Re-run manually: bash $DEPLOY_SCRIPT"
      # --run aggregates function exit codes, so logging alone is not enough.
      return 1
    fi
    msg_success "Harness deploy.sh completed."

    msg_success "Harness deployed at $HARNESS_DIR. Open a new shell to pick up its shell config."
    if [ -f "$HARNESS_DIR/BOOTSTRAP.md" ] && [ ! -f "$HARNESS_DIR/CONTEXT/.bootstrapped" ]; then
      msg_info "Fresh OPS copy detected: your FIRST Claude Code session in $HARNESS_DIR"
      msg_info "will run the BOOTSTRAP interview to personalize the harness. Just launch and follow along."
    fi
  }

  # --- MENU & EXECUTION ---

  # Maps a menu keyword to its action. Used only by the --run non-interactive
  # path; it MIRRORS the whiptail dispatch at the end of main(), so keep the
  # two in sync when adding an item. (The interactive path is left untouched to
  # preserve its exact behavior.)
  run_menu_item() {
    case "$1" in
      BASE)
        if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
          install_debian_base
        elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
          install_arch_base
        elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
          install_fedora_base
        fi
        install_cloudflared
        install_superfile
        install_nordvpn ;;
      NODE)     install_node_env ;;
      PYTHON)   install_python_env ;;
      SHELL)    setup_shell_env ;;
      STOW)     deploy_stow; deploy_claude_config ;;
      CLITOOLS) install_cli_tools ;;
      HERDR)    install_herdr ;;
      SWAP)     setup_swapfile ;;
      DOCKER)   install_docker ;;
      TMUX)     setup_tmux_persistence ;;
      BRAVE)    install_brave ;;
      ROOT)     setup_root_profile ;;
      NOPASS)   configure_passwordless_sudo ;;
      SSHKEY)   setup_github_ssh ;;
      HARNESS)  setup_harness ;;
      *) msg_error "Unknown --run item: '$1'"; return 2 ;;
    esac
  }

  # Non-interactive path: run the named items directly, then exit with the
  # aggregate status (non-zero if any item failed) so callers like the
  # migration runner can detect a failed install and fail closed.
  if [ -n "$RUN_ITEMS" ]; then
    msg_header "Non-interactive run: $RUN_ITEMS"
    local _rc=0 _item
    local -a _items
    IFS=',' read -r -a _items <<< "$RUN_ITEMS"
    for _item in "${_items[@]}"; do
      _item="${_item// /}"
      [ -z "$_item" ] && continue
      run_menu_item "$_item" || _rc=$?
    done
    echo -e "\n${GREEN}--run complete (exit ${_rc}).${NC}"
    exit "$_rc"
  fi

  # Build menu items dynamically so the ROOT option is hidden when we're
  # already running as root — there's no "regular user" to mirror configs from.
  local MENU_ITEMS=(
    "BASE"   "OS Updates & Core Packages" ON
    "NODE"   "Node.js, NVM, pnpm" ON
    "PYTHON" "Python, pyenv, pip packages" ON
    "SHELL"  "Zsh, OMZ, OMP, & TPM" ON
    "STOW"   "Deploy Repo configs" ON
    "CLITOOLS" "Modern CLI tools (bat, eza, fd, zoxide, delta, dust, lazygit...)" ON
    "TMUX"   "Tmux persistence (auto-attach + systemd boot)" ON
    "DOCKER" "Docker Engine (CE + compose plugin)" OFF
    "BRAVE"  "Brave Browser" OFF
    "HERDR"  "Herdr multiplexer (pinned)" OFF
  )
  if [ "$EUID" -ne 0 ]; then
    MENU_ITEMS+=("ROOT" "Replicate profile to root user" OFF)
    MENU_ITEMS+=("NOPASS" "Enable passwordless sudo for current user" OFF)
  fi
  # Offer SWAP only when none is configured (always-on for the rare case where it'd help)
  if [ -z "$(swapon --show=NAME --noheadings 2>/dev/null)" ]; then
    local _RAM_GB
    _RAM_GB=$(awk '/MemTotal/ {printf "%d", ($2/1024/1024)+0.5}' /proc/meminfo)
    MENU_ITEMS+=("SWAP" "Create ${_RAM_GB}G swapfile (matches RAM, none currently)" ON)
  fi
  MENU_ITEMS+=("SSHKEY" "GitHub SSH key, CLI & auth" OFF)
  MENU_ITEMS+=("HARNESS" "AI Harness — OPS template / private COWORK (needs SSHKEY)" OFF)

  CHOICES=$(whiptail --title "Linux Environment Setup" --checklist \
    "Select components to install/deploy (Space to toggle, Enter to confirm):" 26 78 11 \
    "${MENU_ITEMS[@]}" 3>&1 1>&2 2>&3)

  if [ -z "$CHOICES" ]; then
    msg_warn "Installation cancelled."
    exit 0
  fi

  if [[ $CHOICES == *"BASE"* ]]; then
    if [[ "$OS_ID" == "debian" || "$OS_ID" == "ubuntu" || "$OS_ID" == "kali" || "$OS_LIKE" == *"debian"* ]]; then
      install_debian_base
    elif [[ "$OS_ID" == "arch" || "$OS_LIKE" == *"arch"* ]]; then
      install_arch_base
    elif [[ "$OS_ID" == "fedora" || "$OS_LIKE" == *"fedora"* ]]; then
      install_fedora_base
    fi
    # OS-agnostic binary installs — no apt repo for every distro/codename
    install_cloudflared
    install_superfile
    # Vendor installer picks the right package manager itself; pairs with the
    # `vpn` helper that STOW deploys.
    install_nordvpn
  fi

  if [[ $CHOICES == *"NODE"* ]]; then install_node_env; fi
  if [[ $CHOICES == *"PYTHON"* ]]; then install_python_env; fi
  if [[ $CHOICES == *"SHELL"* ]]; then setup_shell_env; fi
  if [[ $CHOICES == *"STOW"* ]]; then deploy_stow; fi

  # Claude config uses absolute symlinks (not stow) to survive chained symlinks for root sharing
  if [[ $CHOICES == *"STOW"* ]]; then deploy_claude_config; fi

  # After STOW so the bat/ theme is in place before install_cli_tools builds
  # bat's theme cache.
  if [[ $CHOICES == *"CLITOOLS"* ]]; then install_cli_tools; fi

  # AI CLIs always install via vendor scripts — fast, idempotent, the core of this setup
  install_ai_tools

  # Claude plugins: self-gates if claude CLI or settings are missing
  retire_claude_plugins

  if [[ $CHOICES == *"SWAP"* ]]; then setup_swapfile; fi
  if [[ $CHOICES == *"DOCKER"* ]]; then install_docker; fi
  if [[ $CHOICES == *"TMUX"* ]]; then setup_tmux_persistence; fi
  if [[ $CHOICES == *"BRAVE"* ]]; then install_brave; fi
  if [[ $CHOICES == *"HERDR"* ]]; then install_herdr; fi
  if [[ $CHOICES == *"ROOT"* ]]; then setup_root_profile; fi
  if [[ $CHOICES == *"NOPASS"* ]]; then configure_passwordless_sudo; fi
  if [[ $CHOICES == *"SSHKEY"* ]]; then setup_github_ssh; fi

  # HARNESS runs LAST — requires gh auth established by SSHKEY. Deploys
  # private COWORK when the gh user has access, public OPS otherwise.
  if [[ $CHOICES == *"HARNESS"* ]]; then setup_harness; fi

  echo -e "\n${GREEN}Setup complete. Restart your terminal to apply shell changes.${NC}"
}

# Execute the buffered payload.
main "$@"

# Explicit exit so `curl ... | bash` doesn't sit waiting for more
# script content after main returns. Bash piped from a network
# stream occasionally doesn't see EOF cleanly and hangs at the
# end; explicit exit short-circuits that.
exit 0
