#!/usr/bin/env bash
# =============================================================================
# CloudMax Automated Setup Assistant (macOS / Linux / WSL)
# =============================================================================
# Guides open-source contributors and users through environment checks,
# permission-gated installation of missing prerequisites, .env configuration,
# and starting their chosen CloudMax workflow.
#
# Usage:
#   ./setup.sh                          # Interactive menu
#   ./setup.sh --mode full              # Full Docker stack
#   ./setup.sh --mode frontend          # Frontend local dev (Docker backend + local Vite)
#   ./setup.sh --mode backend           # Backend local dev (Docker deps + local Uvicorn)
#   ./setup.sh --mode preview           # Frontend preview only (Node.js only, no Docker)
#   ./setup.sh --check                  # Check prerequisites & config without making changes
#   ./setup.sh --dry-run                # Alias for --check
#   ./setup.sh --help                   # Show usage information
#
# Safety guarantee:
#   This script NEVER installs software, modifies system services, or overwrites
#   existing .env files without first showing the exact action/command and
#   receiving explicit confirmation ([y/N], default No).
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# -----------------------------------------------------------------------------
# CLI Flags & Defaults
# -----------------------------------------------------------------------------
MODE=""
CHECK_ONLY=0
MISSING_REQUIRED=0

# Colors (disabled automatically when output is not a TTY)
if [[ -t 1 ]]; then
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  CYAN='\033[0;36m'
  BOLD='\033[1m'
  DIM='\033[2m'
  NC='\033[0m'
else
  RED='' GREEN='' YELLOW='' BLUE='' CYAN='' BOLD='' DIM='' NC=''
fi

# -----------------------------------------------------------------------------
# Output Helpers
# -----------------------------------------------------------------------------
print_banner() {
  echo ""
  echo -e "${CYAN}${BOLD}============================================================${NC}"
  echo -e "${CYAN}${BOLD}               CloudMax Automated Setup                     ${NC}"
  echo -e "${CYAN}${BOLD}============================================================${NC}"
  echo -e "${DIM}AI-powered SRE Alert Dashboard — Open-Source Setup Assistant${NC}"
  echo ""
}

info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
ok()      { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
err()     { echo -e "${RED}[ERR]${NC}  $*" >&2; }
section() { echo ""; echo -e "${BOLD}--- $* ---${NC}"; }

usage() {
  cat <<'EOF'
CloudMax Automated Setup Assistant

Usage:
  ./setup.sh [OPTIONS]

Options:
  --mode <mode>   Select workflow directly instead of showing the menu:
                    full      Full application stack via Docker Compose
                    frontend  Frontend local development (Docker backend + local Vite)
                    backend   Backend local development (Docker deps + local Uvicorn)
                    preview   Frontend UI preview only (Node.js only, no Docker)
  --check         Dry-run: inspect prerequisites, ports, and .env files only
  --dry-run       Alias for --check
  -h, --help      Display this help message

Examples:
  ./setup.sh
  ./setup.sh --mode full
  ./setup.sh --mode preview --check
EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      if [[ $# -lt 2 ]]; then
        err "--mode requires a value: full | frontend | backend | preview"
        exit 1
      fi
      MODE="$2"
      shift 2
      ;;
    --mode=*)
      MODE="${1#*=}"
      shift
      ;;
    --check|--dry-run)
      CHECK_ONLY=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      err "Unknown option: $1"
      echo ""
      usage
      exit 1
      ;;
  esac
done

# -----------------------------------------------------------------------------
# Permission Prompt (Defaults to NO; never auto-approves)
# -----------------------------------------------------------------------------
ask_permission() {
  local prompt="$1"
  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    return 1
  fi
  if [[ ! -t 0 ]]; then
    warn "Non-interactive terminal detected; skipping action that requires permission: $prompt"
    return 1
  fi
  local reply=""
  printf "%b" "${YELLOW}${BOLD}${prompt} [y/N]: ${NC}"
  read -r reply || true
  case "$reply" in
    y|Y|yes|YES|Yes) return 0 ;;
    *) return 1 ;;
  esac
}

# -----------------------------------------------------------------------------
# OS & Package Manager Detection
# -----------------------------------------------------------------------------
OS_TYPE="unknown"
PKG_MANAGER="none"

detect_environment() {
  local uname_s
  uname_s="$(uname -s 2>/dev/null || echo unknown)"
  case "$uname_s" in
    Darwin) OS_TYPE="macos" ;;
    Linux)  OS_TYPE="linux" ;;
    MINGW*|MSYS*|CYGWIN*) OS_TYPE="windows_gitbash" ;;
    *) OS_TYPE="unknown" ;;
  esac

  if command -v brew >/dev/null 2>&1; then
    PKG_MANAGER="brew"
  elif command -v apt-get >/dev/null 2>&1; then
    PKG_MANAGER="apt"
  elif command -v dnf >/dev/null 2>&1; then
    PKG_MANAGER="dnf"
  elif command -v pacman >/dev/null 2>&1; then
    PKG_MANAGER="pacman"
  elif command -v apk >/dev/null 2>&1; then
    PKG_MANAGER="apk"
  else
    PKG_MANAGER="none"
  fi
}

# Return sudo prefix if not already root
sudo_prefix() {
  if [[ "$(id -u)" -eq 0 ]]; then
    echo ""
  elif command -v sudo >/dev/null 2>&1; then
    echo "sudo "
  else
    echo ""
  fi
}

# -----------------------------------------------------------------------------
# Version Comparison Helper (major.minor >= req_major.req_minor)
# -----------------------------------------------------------------------------
version_ge() {
  local actual="$1"
  local req_major="$2"
  local req_minor="${3:-0}"

  local clean
  clean="$(echo "$actual" | sed -E 's/^[^0-9]*([0-9]+(\.[0-9]+)?).*/\1/')"
  local a_major a_minor
  a_major="$(echo "$clean" | cut -d. -f1)"
  a_minor="$(echo "$clean" | cut -d. -f2 -s)"
  a_minor="${a_minor:-0}"

  if [[ -z "$a_major" ]]; then
    return 1
  fi
  if [[ "$a_major" -gt "$req_major" ]]; then
    return 0
  fi
  if [[ "$a_major" -eq "$req_major" && "$a_minor" -ge "$req_minor" ]]; then
    return 0
  fi
  return 1
}

# -----------------------------------------------------------------------------
# Permission-Gated Package Installer
# -----------------------------------------------------------------------------
run_permitted_install() {
  local tool_name="$1"
  local reason="$2"
  local install_cmd="$3"
  local manual_url="$4"

  echo ""
  echo -e "  ${BOLD}Required software:${NC} ${tool_name}"
  echo -e "  ${BOLD}Why it is needed:${NC}  ${reason}"
  if [[ -n "$install_cmd" ]]; then
    echo -e "  ${BOLD}Install command:${NC}   ${CYAN}${install_cmd}${NC}"
  fi
  echo -e "  ${BOLD}Manual install:${NC}    ${manual_url}"

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    info "[--check mode] Not installing ${tool_name}. Run without --check to be prompted."
    MISSING_REQUIRED=1
    return 1
  fi

  if [[ -z "$install_cmd" ]]; then
    warn "Automatic install command is not available for your package manager (${PKG_MANAGER})."
    warn "Please install ${tool_name} manually from: ${manual_url}"
    MISSING_REQUIRED=1
    return 1
  fi

  if ask_permission "Do you grant permission to install ${tool_name} by running the command above?"; then
    info "Installing ${tool_name}..."
    if bash -c "$install_cmd"; then
      ok "${tool_name} installation completed."
      return 0
    else
      err "Installation of ${tool_name} failed. You can install it manually from: ${manual_url}"
      MISSING_REQUIRED=1
      return 1
    fi
  else
    warn "Skipped installing ${tool_name} (permission not granted)."
    info "Manual install link: ${manual_url}"
    MISSING_REQUIRED=1
    return 1
  fi
}

# Ensure Homebrew on macOS (only with explicit permission)
ensure_homebrew_if_macos() {
  if [[ "$OS_TYPE" != "macos" || "$PKG_MANAGER" != "none" ]]; then
    return 0
  fi
  local brew_cmd='/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
  if run_permitted_install \
    "Homebrew (macOS package manager)" \
    "Needed to automatically install missing developer tools on macOS" \
    "$brew_cmd" \
    "https://brew.sh"; then
    # Add brew to current shell PATH if installed in standard Apple Silicon or Intel prefix
    if [[ -x "/opt/homebrew/bin/brew" ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
      PKG_MANAGER="brew"
    elif [[ -x "/usr/local/bin/brew" ]]; then
      eval "$(/usr/local/bin/brew shellenv)"
      PKG_MANAGER="brew"
    fi
  fi
}

# -----------------------------------------------------------------------------
# Prerequisite Checks
# -----------------------------------------------------------------------------
check_docker() {
  local sp
  sp="$(sudo_prefix)"

  if command -v docker >/dev/null 2>&1; then
    local ver
    ver="$(docker --version 2>/dev/null || echo 'installed')"
    ok "Docker Engine found (${ver})"
  else
    warn "Docker Engine is not installed."
    ensure_homebrew_if_macos
    local cmd=""
    case "$PKG_MANAGER" in
      brew)   cmd="brew install --cask docker" ;;
      apt)    cmd="${sp}apt-get update && ${sp}apt-get install -y docker.io docker-compose-v2" ;;
      dnf)    cmd="${sp}dnf install -y docker docker-compose-plugin" ;;
      pacman) cmd="${sp}pacman -Sy --noconfirm docker docker-compose" ;;
      apk)    cmd="${sp}apk add --no-cache docker docker-cli-compose" ;;
    esac
    run_permitted_install \
      "Docker Engine" \
      "Runs CloudMax containers (PostgreSQL, Redis, Backend, Frontend, Langfuse)" \
      "$cmd" \
      "https://docs.docker.com/get-docker/" || return 1
  fi

  # Check Docker Compose v2
  if docker compose version >/dev/null 2>&1; then
    local cver
    cver="$(docker compose version 2>/dev/null | head -n 1)"
    ok "Docker Compose v2 found (${cver})"
  else
    warn "Docker Compose v2 ('docker compose') is not available."
    local ccmd=""
    case "$PKG_MANAGER" in
      brew)   ccmd="brew install docker-compose" ;;
      apt)    ccmd="${sp}apt-get update && ${sp}apt-get install -y docker-compose-v2" ;;
      dnf)    ccmd="${sp}dnf install -y docker-compose-plugin" ;;
      pacman) ccmd="${sp}pacman -Sy --noconfirm docker-compose" ;;
      apk)    ccmd="${sp}apk add --no-cache docker-cli-compose" ;;
    esac
    run_permitted_install \
      "Docker Compose v2" \
      "Orchestrates CloudMax multi-container stacks" \
      "$ccmd" \
      "https://docs.docker.com/compose/install/" || return 1
  fi

  # Check if Docker daemon is running
  if docker info >/dev/null 2>&1; then
    ok "Docker daemon is running."
  else
    warn "Docker daemon is not running (or current user lacks permission to access the Docker socket)."
    if [[ "$CHECK_ONLY" -eq 1 ]]; then
      info "[--check mode] Start Docker Desktop (macOS/Windows) or run 'sudo systemctl start docker' (Linux)."
      MISSING_REQUIRED=1
      return 1
    fi

    if [[ "$OS_TYPE" == "macos" ]]; then
      if ask_permission "Do you grant permission to launch Docker Desktop now (open -a Docker)?"; then
        open -a Docker || true
        info "Waiting up to 45s for Docker Desktop to start..."
        local waited=0
        while [[ $waited -lt 45 ]]; do
          if docker info >/dev/null 2>&1; then
            ok "Docker daemon is now running."
            return 0
          fi
          sleep 3
          waited=$((waited + 3))
        done
        warn "Docker Desktop is still starting. Wait until it finishes, then re-run ./setup.sh."
        MISSING_REQUIRED=1
      else
        warn "Please start Docker Desktop manually and re-run ./setup.sh."
        MISSING_REQUIRED=1
      fi
    elif [[ "$OS_TYPE" == "linux" ]] && command -v systemctl >/dev/null 2>&1; then
      local start_cmd="${sp}systemctl start docker"
      echo -e "  ${BOLD}Command:${NC} ${CYAN}${start_cmd}${NC}"
      if ask_permission "Do you grant permission to start the Docker service now?"; then
        if bash -c "$start_cmd" && docker info >/dev/null 2>&1; then
          ok "Docker daemon is now running."
        else
          warn "Could not connect to Docker daemon. You may need to add your user to the 'docker' group (sudo usermod -aG docker \$USER) and re-login."
          MISSING_REQUIRED=1
        fi
      else
        warn "Please start the Docker daemon manually before launching Docker stacks."
        MISSING_REQUIRED=1
      fi
    else
      warn "Please start Docker manually before launching Docker stacks."
      MISSING_REQUIRED=1
    fi
  fi
}

check_make() {
  local sp
  sp="$(sudo_prefix)"

  if command -v make >/dev/null 2>&1; then
    local mver
    mver="$(make --version 2>/dev/null | head -n 1)"
    ok "GNU Make found (${mver})"
  else
    warn "GNU Make is not installed."
    ensure_homebrew_if_macos
    local cmd=""
    case "$PKG_MANAGER" in
      brew)   cmd="brew install make" ;;
      apt)    cmd="${sp}apt-get update && ${sp}apt-get install -y make" ;;
      dnf)    cmd="${sp}dnf install -y make" ;;
      pacman) cmd="${sp}pacman -Sy --noconfirm make" ;;
      apk)    cmd="${sp}apk add --no-cache make" ;;
    esac
    run_permitted_install \
      "GNU Make" \
      "Runs CloudMax stack management and database migration targets in Makefile" \
      "$cmd" \
      "https://www.gnu.org/software/make/" || true
  fi
}

check_node() {
  local sp
  sp="$(sudo_prefix)"
  local need_install=0

  if command -v node >/dev/null 2>&1; then
    local nver
    nver="$(node -v 2>/dev/null || echo '0.0.0')"
    if version_ge "$nver" 18 0; then
      ok "Node.js found (${nver}, requires >= 18.0)"
    else
      warn "Node.js ${nver} is older than the required v18.0+."
      need_install=1
    fi
  else
    warn "Node.js (>= 18) is not installed."
    need_install=1
  fi

  if [[ "$need_install" -eq 1 ]]; then
    ensure_homebrew_if_macos
    local cmd=""
    case "$PKG_MANAGER" in
      brew)   cmd="brew install node" ;;
      apt)    cmd="${sp}apt-get update && ${sp}apt-get install -y nodejs npm" ;;
      dnf)    cmd="${sp}dnf install -y nodejs npm" ;;
      pacman) cmd="${sp}pacman -Sy --noconfirm nodejs npm" ;;
      apk)    cmd="${sp}apk add --no-cache nodejs npm" ;;
    esac
    run_permitted_install \
      "Node.js (18+) & npm" \
      "Builds and serves the CloudMax React/Vite frontend" \
      "$cmd" \
      "https://nodejs.org/en/download" || return 1
  fi

  if command -v npm >/dev/null 2>&1; then
    ok "npm found (v$(npm -v 2>/dev/null || echo 'unknown'))"
  else
    warn "npm is not installed."
    local npm_cmd=""
    case "$PKG_MANAGER" in
      brew)   npm_cmd="brew install node" ;;
      apt)    npm_cmd="${sp}apt-get update && ${sp}apt-get install -y npm" ;;
      dnf)    npm_cmd="${sp}dnf install -y npm" ;;
      pacman) npm_cmd="${sp}pacman -Sy --noconfirm npm" ;;
      apk)    npm_cmd="${sp}apk add --no-cache npm" ;;
    esac
    run_permitted_install \
      "npm" \
      "Installs frontend JavaScript dependencies" \
      "$npm_cmd" \
      "https://nodejs.org/en/download" || true
  fi
}

PYTHON_BIN=""

find_python312() {
  local candidate
  for candidate in python3.13 python3.12 python3 python; do
    if command -v "$candidate" >/dev/null 2>&1; then
      local pver
      pver="$("$candidate" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo '0.0')"
      if version_ge "$pver" 3 12; then
        PYTHON_BIN="$candidate"
        return 0
      fi
    fi
  done
  return 1
}

check_python() {
  local sp
  sp="$(sudo_prefix)"

  if find_python312; then
    local full_ver
    full_ver="$("$PYTHON_BIN" --version 2>/dev/null)"
    ok "Python found (${full_ver} via '${PYTHON_BIN}', requires >= 3.12)"
  else
    local existing=""
    if command -v python3 >/dev/null 2>&1; then
      existing=" (found $(python3 --version 2>/dev/null), but CloudMax backend requires Python 3.12+)"
    fi
    warn "Python 3.12+ is not installed${existing}."
    ensure_homebrew_if_macos
    local cmd=""
    case "$PKG_MANAGER" in
      brew)   cmd="brew install python@3.12" ;;
      apt)    cmd="${sp}apt-get update && ${sp}apt-get install -y python3.12 python3.12-venv python3-pip" ;;
      dnf)    cmd="${sp}dnf install -y python3.12 python3-pip" ;;
      pacman) cmd="${sp}pacman -Sy --noconfirm python python-pip" ;;
      apk)    cmd="${sp}apk add --no-cache python3 py3-pip" ;;
    esac
    if run_permitted_install \
      "Python 3.12+ (with venv & pip)" \
      "Runs the CloudMax FastAPI backend locally" \
      "$cmd" \
      "https://www.python.org/downloads/"; then
      find_python312 || true
    fi
  fi

  # Verify venv & pip if Python 3.12+ is available
  if [[ -n "$PYTHON_BIN" ]]; then
    if "$PYTHON_BIN" -m venv --help >/dev/null 2>&1; then
      ok "Python venv module is available."
    else
      warn "Python venv module is missing."
      local vcmd=""
      case "$PKG_MANAGER" in
        apt) vcmd="${sp}apt-get update && ${sp}apt-get install -y python3-venv" ;;
      esac
      run_permitted_install \
        "Python venv module" \
        "Creates an isolated virtual environment for backend dependencies" \
        "$vcmd" \
        "https://docs.python.org/3/library/venv.html" || true
    fi
  fi
}

# -----------------------------------------------------------------------------
# Port Availability Check
# -----------------------------------------------------------------------------
is_port_in_use() {
  local port="$1"
  if command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"$port" -sTCP:LISTEN -n -P >/dev/null 2>&1
    return $?
  elif command -v ss >/dev/null 2>&1; then
    ss -tln 2>/dev/null | grep -Eq "[:.]${port}[[:space:]]"
    return $?
  elif command -v netstat >/dev/null 2>&1; then
    netstat -tln 2>/dev/null | grep -Eq "[:.]${port}[[:space:]]"
    return $?
  fi
  return 1
}

check_ports() {
  section "Checking Port Availability"
  local any_busy=0
  local port
  for port in "$@"; do
    if is_port_in_use "$port"; then
      warn "Port ${port} appears to be in use by another process."
      any_busy=1
    else
      ok "Port ${port} is available."
    fi
  done
  if [[ "$any_busy" -eq 1 ]]; then
    info "If a conflicting service is running on any port above, stop it before starting CloudMax."
  fi
}

# -----------------------------------------------------------------------------
# Secret Generation & Environment File Setup
# -----------------------------------------------------------------------------
generate_hex_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import secrets; print(secrets.token_hex(32))"
  elif command -v node >/dev/null 2>&1; then
    node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
  else
    echo ""
  fi
}

set_env_var() {
  local file="$1"
  local key="$2"
  local value="$3"
  local tmp_file="${file}.tmp.$$"

  awk -v k="$key" -v v="$value" '
    BEGIN { found = 0 }
    index($0, k "=") == 1 { print k "=" v; found = 1; next }
    { print }
    END { if (!found) print k "=" v }
  ' "$file" > "$tmp_file"
  mv "$tmp_file" "$file"
}

setup_env_file() {
  local example_file="$1"
  local target_file="$2"
  local label="$3"
  local offer_jwt="${4:-0}"

  if [[ ! -f "$example_file" ]]; then
    err "Template file not found: ${example_file}"
    MISSING_REQUIRED=1
    return 1
  fi

  if [[ -f "$target_file" ]]; then
    ok "${label} already exists (${target_file}) — preserving your existing configuration."
    return 0
  fi

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    warn "${label} not yet created (${target_file}). Run ./setup.sh to generate it from ${example_file}."
    return 0
  fi

  info "Creating ${target_file} from ${example_file}..."
  cp "$example_file" "$target_file"
  chmod 600 "$target_file" 2>/dev/null || true
  ok "Created ${target_file}."

  if [[ "$offer_jwt" -eq 1 ]]; then
    if ask_permission "Generate a secure random JWT_SECRET_KEY in ${target_file} automatically?"; then
      local secret
      secret="$(generate_hex_secret)"
      if [[ -n "$secret" ]]; then
        set_env_var "$target_file" "JWT_SECRET_KEY" "$secret"
        ok "Generated and saved JWT_SECRET_KEY in ${target_file}."
      else
        warn "Could not auto-generate JWT_SECRET_KEY (openssl/python3/node unavailable). Please set it manually in ${target_file}."
      fi
    else
      info "You can set JWT_SECRET_KEY later in ${target_file}."
    fi
  fi
}

# -----------------------------------------------------------------------------
# Interactive Mode Menu
# -----------------------------------------------------------------------------
select_mode_interactive() {
  if [[ -n "$MODE" ]]; then
    return 0
  fi

  if [[ ! -t 0 ]]; then
    MODE="full"
    info "Non-interactive session: defaulting to '--mode full'."
    return 0
  fi

  echo "Choose how you would like to run CloudMax:"
  echo ""
  echo -e "  ${BOLD}1) Full Application Stack (Docker)${NC}       ${DIM}[Recommended] Complete app in containers${NC}"
  echo -e "  ${BOLD}2) Frontend Local Development${NC}            ${DIM}Backend in Docker + local Vite dev server${NC}"
  echo -e "  ${BOLD}3) Backend Local Development${NC}             ${DIM}Postgres/Redis/Frontend in Docker + local FastAPI${NC}"
  echo -e "  ${BOLD}4) Frontend UI Preview Only (No Docker)${NC}  ${DIM}Node.js only — instant preview with built-in mock API${NC}"
  echo ""
  local choice=""
  printf "%b" "${CYAN}Select an option [1-4] (default: 1): ${NC}"
  read -r choice || true
  case "${choice:-1}" in
    1|full)     MODE="full" ;;
    2|frontend) MODE="frontend" ;;
    3|backend)  MODE="backend" ;;
    4|preview)  MODE="preview" ;;
    *)
      err "Invalid selection '${choice}'. Please choose 1, 2, 3, or 4."
      exit 1
      ;;
  esac
}

# -----------------------------------------------------------------------------
# Workflow Execution
# -----------------------------------------------------------------------------
run_workflow_full() {
  section "Step 1: Checking Prerequisites (Full Docker Stack)"
  check_docker || true
  check_make || true

  section "Step 2: Environment Configuration"
  setup_env_file "core/backend/.env.example" "core/backend/.env" "Backend .env" 1
  setup_env_file "agents/code-triage/.env.example" "agents/code-triage/.env" "Code Triage Agent .env" 0

  check_ports 3101 3100 8080 3000 5432 6379

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    return 0
  fi

  if [[ "$MISSING_REQUIRED" -eq 1 ]]; then
    section "Action Required"
    warn "One or more required prerequisites are missing or not running. Install/start them and re-run ./setup.sh --mode full."
    return 1
  fi

  section "Step 3: Launch Full Stack"
  local start_cmd="make full-stack up"
  if ! command -v make >/dev/null 2>&1; then
    start_cmd="MCP_MTLS_ENABLED=false docker compose up -d --build"
  fi
  echo -e "  ${BOLD}Command:${NC} ${CYAN}${start_cmd}${NC}"
  if ask_permission "Start the CloudMax full Docker stack now?"; then
    bash -c "$start_cmd"
    echo ""
    ok "CloudMax Full Stack is up and running!"
    echo "  Frontend (HTTPS): https://localhost:3101 (accept self-signed cert warning)"
    echo "  Backend API:      http://localhost:8080"
    echo "  Langfuse UI:      http://localhost:3000"
    echo ""
    echo "  Stop anytime with: make full-stack down"
  else
    info "Setup complete! Start anytime with: ${start_cmd}"
  fi
}

run_workflow_frontend() {
  section "Step 1: Checking Prerequisites (Frontend Local Dev)"
  check_docker || true
  check_make || true
  check_node || true

  section "Step 2: Environment Configuration"
  setup_env_file "core/backend/.env.example" "core/backend/.env" "Backend .env" 1

  check_ports 3000 8000 3001

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    return 0
  fi

  if [[ "$MISSING_REQUIRED" -eq 1 ]]; then
    section "Action Required"
    warn "One or more required prerequisites are missing. Install/start them and re-run ./setup.sh --mode frontend."
    return 1
  fi

  section "Step 3: Install Frontend Dependencies"
  echo -e "  ${BOLD}Command:${NC} ${CYAN}npm install${NC}"
  if ask_permission "Install frontend npm dependencies now?"; then
    npm install
    ok "Frontend dependencies installed."
  else
    info "Skipped npm install. Run 'npm install' before starting the dev server."
  fi

  section "Step 4: Start Backend Docker Stack"
  echo -e "  ${BOLD}Command:${NC} ${CYAN}make frontend-development-stack up${NC}"
  if ask_permission "Start the backend Docker services for frontend development now?"; then
    make frontend-development-stack up
    ok "Backend Docker services are running (API: http://localhost:8000, Langfuse: http://localhost:3001)."
  else
    info "Start backend services anytime with: make frontend-development-stack up"
  fi

  echo ""
  ok "Frontend local dev setup is ready!"
  echo "  Start the Vite frontend dev server with:"
  echo "    npm run dev"
  echo "  Then open: http://localhost:3000"
}

run_workflow_backend() {
  section "Step 1: Checking Prerequisites (Backend Local Dev)"
  check_docker || true
  check_make || true
  check_python || true

  section "Step 2: Environment Configuration"
  setup_env_file "core/backend/.env.example" "core/backend/.env" "Backend .env" 1

  check_ports 8000 8443 5432 6379

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    return 0
  fi

  if [[ "$MISSING_REQUIRED" -eq 1 ]]; then
    section "Action Required"
    warn "One or more required prerequisites are missing. Install/start them and re-run ./setup.sh --mode backend."
    return 1
  fi

  section "Step 3: Python Virtual Environment & Dependencies"
  local venv_dir="core/backend/.venv"
  if [[ -d "$venv_dir" ]]; then
    ok "Virtual environment already exists at ${venv_dir}."
  else
    echo -e "  ${BOLD}Command:${NC} ${CYAN}${PYTHON_BIN} -m venv ${venv_dir}${NC}"
    if ask_permission "Create Python virtual environment at ${venv_dir}?"; then
      "$PYTHON_BIN" -m venv "$venv_dir"
      ok "Created virtual environment at ${venv_dir}."
    fi
  fi

  if [[ -x "${venv_dir}/bin/python" ]]; then
    echo -e "  ${BOLD}Command:${NC} ${CYAN}${venv_dir}/bin/python -m pip install -r core/backend/py_requirements.txt${NC}"
    if ask_permission "Install Python backend dependencies into ${venv_dir}?"; then
      "${venv_dir}/bin/python" -m pip install -r core/backend/py_requirements.txt
      ok "Backend Python dependencies installed."
    fi
  fi

  section "Step 4: Start Supporting Docker Services"
  echo -e "  ${BOLD}Command:${NC} ${CYAN}make backend-development-stack up${NC}"
  if ask_permission "Start supporting Docker services (PostgreSQL, Redis, Frontend) now?"; then
    make backend-development-stack up
    ok "Supporting services are running."
  fi

  echo ""
  ok "Backend local dev setup is ready!"
  echo "  Run the FastAPI server locally:"
  echo "    cd core/backend"
  echo "    source .venv/bin/activate"
  echo "    uvicorn src.server.web:app --reload --host 0.0.0.0 --port 8000"
  echo ""
  echo "  Backend API: http://localhost:8000"
  echo "  Frontend:    https://localhost:8443"
}

run_workflow_preview() {
  section "Step 1: Checking Prerequisites (Frontend Preview Only — No Docker)"
  check_node || true

  check_ports 3000

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    return 0
  fi

  if [[ "$MISSING_REQUIRED" -eq 1 ]]; then
    section "Action Required"
    warn "Node.js 18+ and npm are required for the frontend preview. Install them and re-run ./setup.sh --mode preview."
    return 1
  fi

  section "Step 2: Install Frontend Dependencies"
  if [[ -d "node_modules" && -d "core/frontend/node_modules" ]] || [[ -d "node_modules/vite" ]]; then
    ok "Dependencies appear to be installed already."
    if ask_permission "Re-run 'npm install' to ensure dependencies are up to date?"; then
      npm install
      ok "Dependencies updated."
    fi
  else
    echo -e "  ${BOLD}Command:${NC} ${CYAN}npm install${NC}"
    if ask_permission "Install frontend npm dependencies now?"; then
      npm install
      ok "Frontend dependencies installed."
    else
      info "Skipped npm install. Run 'npm install' before starting the dev server."
    fi
  fi

  section "Step 3: Launch Frontend Preview"
  echo -e "  ${BOLD}Command:${NC} ${CYAN}npm run dev${NC}"
  if ask_permission "Start the CloudMax frontend preview server on http://localhost:3000 now?"; then
    npm run dev
  else
    echo ""
    ok "Preview setup complete!"
    echo "  Start anytime with: npm run dev"
    echo "  Then open:          http://localhost:3000"
  fi
}

# -----------------------------------------------------------------------------
# Main Entrypoint
# -----------------------------------------------------------------------------
main() {
  print_banner
  detect_environment

  info "Detected OS: ${OS_TYPE} | Package manager: ${PKG_MANAGER}"
  if [[ "$OS_TYPE" == "windows_gitbash" ]]; then
    warn "You appear to be running Git Bash on Windows. For native Windows setup, run: .\\setup.ps1 in PowerShell."
  fi
  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    info "Running in --check (dry-run) mode — no software will be installed and no files will be modified."
  fi

  select_mode_interactive

  case "$MODE" in
    full)     run_workflow_full ;;
    frontend) run_workflow_frontend ;;
    backend)  run_workflow_backend ;;
    preview)  run_workflow_preview ;;
    *)
      err "Invalid mode '${MODE}'. Valid modes: full, frontend, backend, preview."
      exit 1
      ;;
  esac

  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    section "Check Summary"
    if [[ "$MISSING_REQUIRED" -eq 0 ]]; then
      ok "All required software prerequisites for '${MODE}' mode are satisfied!"
    else
      warn "Some prerequisites for '${MODE}' mode need attention. Run './setup.sh --mode ${MODE}' to install them with your permission."
    fi
  fi
}

main "$@"
