#!/usr/bin/env bash
set -euo pipefail

# ==========================================================
# CryptoSpike Client - Installer & Management CLI
# Usage:
#   curl -fsSL https://get.cryptospike.biz.id | sudo bash
# ==========================================================

REPO_OWNER="bozid95"
REPO_NAME="cryptospike-client"
BRANCH="${BRANCH:-main}"
INSTALL_BIN_DIR="${INSTALL_BIN_DIR:-/usr/local/bin}"
CONFIG_REF_FILE="${CONFIG_REF_FILE:-/etc/cryptospike.conf}"
START_CONTAINER="${START_CONTAINER:-true}"
YES_MODE="${YES_MODE:-false}"
CUSTOM_PORT=""
COMMAND=""
DIR_EXPLICIT="false"
CLI_INSTALLED_CMD=""

# Determine default installation directory
if [ -n "${INSTALL_DIR:-}" ]; then
  DIR_EXPLICIT="true"
elif [ -f "$CONFIG_REF_FILE" ]; then
  INSTALL_DIR="$(head -n 1 "$CONFIG_REF_FILE" | tr -d '\r\n')"
fi

if [ -z "${INSTALL_DIR:-}" ]; then
  if [ "$(id -u)" -eq 0 ]; then
    if [ -f "/root/cryptospike-client/docker-compose.yml" ] && [ ! -f "/opt/cryptospike-client/docker-compose.yml" ]; then
      INSTALL_DIR="/root/cryptospike-client"
    else
      INSTALL_DIR="/opt/cryptospike-client"
    fi
  elif [ -f "/opt/cryptospike-client/docker-compose.yml" ] && [ ! -f "$HOME/cryptospike-client/docker-compose.yml" ]; then
    INSTALL_DIR="/opt/cryptospike-client"
  else
    INSTALL_DIR="$HOME/cryptospike-client"
  fi
fi

if [ -t 1 ]; then
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  BOLD='\033[1m'
  NC='\033[0m'
else
  RED='' GREEN='' YELLOW='' BLUE='' BOLD='' NC=''
fi

info()  { echo -e "${BLUE}[INFO]${NC} $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# Determine interactive input source (supports both direct execution and curl | bash)
TTY_INPUT=""
if [ -t 0 ]; then
  TTY_INPUT="/dev/stdin"
elif [ -r /dev/tty ] && [ -w /dev/tty ]; then
  TTY_INPUT="/dev/tty"
fi

is_interactive() {
  [ "$YES_MODE" != "true" ] && [ -n "$TTY_INPUT" ]
}

prompt_read() {
  local prompt_text="$1"
  local var_name="$2"
  local default_val="${3:-}"
  local input=""
  if [ -n "$default_val" ]; then
    printf "%s [%s]: " "$prompt_text" "$default_val" >&2
  else
    printf "%s: " "$prompt_text" >&2
  fi
  IFS= read -r input <"$TTY_INPUT" || true
  if [ -z "$input" ]; then
    input="$default_val"
  fi
  printf -v "$var_name" '%s' "$input"
}

prompt_secret() {
  local prompt_text="$1"
  local var_name="$2"
  local input=""
  printf "%s: " "$prompt_text" >&2
  IFS= read -r -s input <"$TTY_INPUT" || true
  printf "\n" >&2
  printf -v "$var_name" '%s' "$input"
}

prompt_confirm() {
  local prompt_text="$1"
  local default_ans="${2:-N}"
  local hint="[y/N]"
  [ "$default_ans" = "Y" ] && hint="[Y/n]"
  local ans=""
  printf "%s %s: " "$prompt_text" "$hint" >&2
  IFS= read -r ans <"$TTY_INPUT" || true
  ans="${ans:-$default_ans}"
  case "$ans" in
    y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

usage() {
  cat <<EOF
CryptoSpike Client Installer & Manager

Usage:
  cryptospike [command] [options]

Commands:
  install          Run installer (Quick or Custom)
  update           Pull latest GHCR image and restart container
  status           Show container status and dashboard URL
  logs             Show recent container logs
  start            Start the container
  stop             Stop the container
  restart          Restart the container
  reset-password   Reset the Admin dashboard password
  edit-env         Edit .env configuration file
  uninstall        Remove container (with optional data/folder removal)

Options:
  --dir <path>     Installation directory (default: \$HOME/cryptospike-client)
  --port <number>  Dashboard port (auto-resolves if in use during install)
  --branch <name>  GitHub branch for config files (default: main)
  --no-start       Download config only without starting Docker container
  -y, --yes        Non-interactive mode (accept defaults & auto-resolve port)
  -h, --help       Show this help message
EOF
}

# Parse subcommand and flags
while [ $# -gt 0 ]; do
  case "$1" in
    install|update|status|logs|start|stop|restart|reset-password|edit-env|uninstall)
      if [ -z "$COMMAND" ]; then
        COMMAND="$1"
        shift
      else
        error "Unexpected extra command: $1"
      fi
      ;;
    --dir)
      [ $# -ge 2 ] || error "Option --dir requires a path argument."
      INSTALL_DIR="$2"
      DIR_EXPLICIT="true"
      shift 2
      ;;
    --port)
      [ $# -ge 2 ] || error "Option --port requires a port number."
      CUSTOM_PORT="$2"
      shift 2
      ;;
    --branch)
      [ $# -ge 2 ] || error "Option --branch requires a branch name."
      BRANCH="$2"
      shift 2
      ;;
    --no-start)
      START_CONTAINER="false"
      shift
      ;;
    -y|--yes)
      YES_MODE="true"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      error "Unknown option or command: $1 (use --help to see available options)"
      ;;
  esac
done

run_privileged() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    error "Root privileges or 'sudo' are required to run: $*"
  fi
}

# --- Docker & Prerequisite Helpers ---
COMPOSE_CMD=""

detect_compose() {
  if docker compose version >/dev/null 2>&1; then
    COMPOSE_CMD="docker compose"
    return 0
  elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE_CMD="docker-compose"
    return 0
  fi
  return 1
}

install_docker_auto() {
  info "Installing Docker & Docker Compose via https://get.docker.com..."
  curl -fsSL https://get.docker.com | run_privileged sh
  if command -v systemctl >/dev/null 2>&1; then
    run_privileged systemctl enable --now docker >/dev/null 2>&1 || true
  fi
  if [ "$(id -u)" -ne 0 ] && [ -n "${USER:-}" ]; then
    run_privileged usermod -aG docker "$USER" >/dev/null 2>&1 || true
  fi
  ok "Docker & Docker Compose installed."
}

check_prerequisites() {
  local require_docker="${1:-true}"
  command -v curl >/dev/null 2>&1 || error "'curl' is required but not installed. Please install curl first."

  if [ "$require_docker" = "true" ]; then
    if ! command -v docker >/dev/null 2>&1; then
      warn "Docker is not installed."
      if is_interactive && prompt_confirm "Install Docker & Docker Compose automatically now?" "N"; then
        install_docker_auto
      else
        error "Docker is required. Install it from https://docs.docker.com/engine/install/ or re-run interactively."
      fi
    fi

    if ! detect_compose; then
      error "Docker Compose was not found. Please install the 'docker compose' plugin or 'docker-compose'."
    fi
  fi
}

# --- Port Helpers ---
is_valid_port() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

is_port_in_use() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -tuln 2>/dev/null | awk '{print $5}' | grep -Eq "(:|\\])${port}$" && return 0
    return 1
  elif command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"$port" -sTCP:LISTEN -P -n >/dev/null 2>&1 && return 0
    return 1
  elif command -v netstat >/dev/null 2>&1; then
    netstat -tuln 2>/dev/null | awk '{print $4}' | grep -Eq "(:|\\])${port}$" && return 0
    return 1
  fi
  return 1
}

find_free_port() {
  local port="${1:-3080}"
  local max_port=$((port + 100))
  while [ "$port" -le "$max_port" ]; do
    if ! is_port_in_use "$port"; then
      echo "$port"
      return 0
    fi
    port=$((port + 1))
  done
  error "Could not find an available port between $1 and $max_port."
}

# --- Env & Instance Helpers ---
get_env_val() {
  local file="$1"
  local key="$2"
  local default_val="${3:-}"
  if [ -f "$file" ]; then
    local val
    val="$(grep -E "^${key}=" "$file" 2>/dev/null | head -n 1 | cut -d'=' -f2- | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)"
    if [ -n "$val" ]; then
      echo "$val"
      return 0
    fi
  fi
  echo "$default_val"
}

set_env_val() {
  local file="$1"
  local key="$2"
  local value="$3"
  local tmp_file="${file}.tmp.$$"
  awk -v k="$key" -v v="$value" '
    BEGIN { updated = 0 }
    $0 ~ "^#?[[:space:]]*" k "=" {
      if (!updated) {
        print k "=" v
        updated = 1
      }
      next
    }
    { print }
    END {
      if (!updated) {
        print k "=" v
      }
    }
  ' "$file" > "$tmp_file"
  mv "$tmp_file" "$file"
}

detect_server_ip() {
  local ip
  ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  echo "${ip:-localhost}"
}

is_installed() {
  [ -d "$INSTALL_DIR" ] && [ -f "$INSTALL_DIR/docker-compose.yml" ]
}

require_installed() {
  if ! is_installed; then
    error "No CryptoSpike Client installation found at ${INSTALL_DIR}. Run 'install' first or pass --dir <path>."
  fi
}

install_cli_shortcut() {
  local target_script="$INSTALL_DIR/manage.sh"
  local raw_url="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${BRANCH}/install.sh"

  if [ -f "${BASH_SOURCE[0]:-}" ] && [ -r "${BASH_SOURCE[0]:-}" ]; then
    local src_path
    src_path="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
    if [ "$src_path" != "$target_script" ]; then
      cp "${BASH_SOURCE[0]}" "$target_script"
    fi
  else
    curl -fsSL "$raw_url" -o "$target_script" 2>/dev/null || return 0
  fi
  chmod 755 "$target_script"

  # Save default install path so 'cryptospike' finds it regardless of user/sudo
  if [ "$(id -u)" -eq 0 ] || [ -w "$(dirname "$CONFIG_REF_FILE")" ]; then
    printf '%s\n' "$INSTALL_DIR" > "$CONFIG_REF_FILE" 2>/dev/null || true
    chmod 644 "$CONFIG_REF_FILE" 2>/dev/null || true
  fi

  # Copy directly into bin dir (avoids broken symlinks into /root when run via sudo)
  if [ -d "$INSTALL_BIN_DIR" ] && [ -w "$INSTALL_BIN_DIR" ]; then
    cp "$target_script" "$INSTALL_BIN_DIR/cryptospike"
    chmod 755 "$INSTALL_BIN_DIR/cryptospike"
    CLI_INSTALLED_CMD="cryptospike"
    ok "Installed 'cryptospike' command at ${INSTALL_BIN_DIR}/cryptospike"
  elif [ -d "$HOME/.local/bin" ] && case ":$PATH:" in *":$HOME/.local/bin:"*) true ;; *) false ;; esac; then
    cp "$target_script" "$HOME/.local/bin/cryptospike"
    chmod 755 "$HOME/.local/bin/cryptospike"
    CLI_INSTALLED_CMD="cryptospike"
    ok "Installed 'cryptospike' command at $HOME/.local/bin/cryptospike"
  else
    CLI_INSTALLED_CMD="$target_script"
    info "Management script saved at ${target_script}"
  fi
}

download_configs() {
  local dest_dir="$1"
  local raw_base="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${BRANCH}"
  local tmp_dir
  tmp_dir="$(mktemp -d)"

  info "Downloading CryptoSpike Client configuration (branch: ${BRANCH})..."
  if ! curl -fsSL "${raw_base}/docker-compose.yml" -o "$tmp_dir/docker-compose.yml"; then
    rm -rf "$tmp_dir"
    error "Failed to download docker-compose.yml"
  fi
  if ! curl -fsSL "${raw_base}/.env.example" -o "$tmp_dir/.env.example"; then
    rm -rf "$tmp_dir"
    error "Failed to download .env.example"
  fi

  mkdir -p "$dest_dir"
  cp "$tmp_dir/docker-compose.yml" "$dest_dir/docker-compose.yml"
  cp "$tmp_dir/.env.example" "$dest_dir/.env.example"
  rm -rf "$tmp_dir"
}

# --- Core Actions ---
do_install_flow() {
  local mode="${1:-auto}" # auto | quick | custom
  local port_val="${CUSTOM_PORT:-3080}"
  local container_name="cryptospike-client"
  local volume_name="cryptospike_data"
  local server_url="https://signal.forlearning.my.id"
  local client_token=""

  check_prerequisites "$START_CONTAINER"

  if [ "$mode" = "custom" ]; then
    echo ""
    echo -e "${BOLD}--- Custom Installation ---${NC}"
    prompt_read "Install directory" INSTALL_DIR "$INSTALL_DIR"
    prompt_read "Container name" container_name "$container_name"
    prompt_read "Database volume name" volume_name "$volume_name"

    local suggested_port="$port_val"
    if is_port_in_use "$suggested_port"; then
      suggested_port="$(find_free_port "$suggested_port")"
      warn "Port ${port_val} is already in use. Suggested free port: ${suggested_port}"
    fi
    while true; do
      prompt_read "Web Dashboard port" port_val "$suggested_port"
      if ! is_valid_port "$port_val"; then
        warn "Invalid port number. Please enter a value between 1 and 65535."
        continue
      fi
      if is_port_in_use "$port_val"; then
        warn "Port ${port_val} is already in use."
        suggested_port="$(find_free_port "$port_val")"
        continue
      fi
      break
    done

    prompt_read "Signal Server URL" server_url "$server_url"
    prompt_read "Client License Token (optional, press Enter to set via Web)" client_token ""

    echo ""
    echo -e "${BOLD}--- Installation Summary ---${NC}"
    echo "  Directory  : ${INSTALL_DIR}"
    echo "  Container  : ${container_name}"
    echo "  DB Volume  : ${volume_name}"
    echo "  Port       : ${port_val}"
    echo "  Server URL : ${server_url}"
    echo "  Token      : ${client_token:-(empty - configure via Web)}"
    echo ""
    if ! prompt_confirm "Proceed with installation?" "Y"; then
      info "Installation cancelled."
      exit 0
    fi
  else
    # Quick / non-interactive mode: auto-resolve port if busy on fresh install
    if [ ! -f "$INSTALL_DIR/.env" ]; then
      if ! is_valid_port "$port_val"; then
        error "Invalid port: ${port_val}"
      fi
      if is_port_in_use "$port_val"; then
        local free_port
        free_port="$(find_free_port "$port_val")"
        warn "Port ${port_val} is already in use."
        info "Automatically switching to available port: ${free_port}"
        port_val="$free_port"
      fi
    fi
  fi

  local was_installed="false"
  is_installed && was_installed="true"

  download_configs "$INSTALL_DIR"

  if [ ! -f "$INSTALL_DIR/.env" ]; then
    cp "$INSTALL_DIR/.env.example" "$INSTALL_DIR/.env"
    set_env_val "$INSTALL_DIR/.env" "PORT" "$port_val"
    if [ "$mode" = "custom" ]; then
      set_env_val "$INSTALL_DIR/.env" "CONTAINER_NAME" "$container_name"
      set_env_val "$INSTALL_DIR/.env" "VOLUME_NAME" "$volume_name"
      set_env_val "$INSTALL_DIR/.env" "SERVER_URL" "$server_url"
      [ -n "$client_token" ] && set_env_val "$INSTALL_DIR/.env" "CLIENT_TOKEN" "$client_token"
    fi
    ok "Created .env (PORT=${port_val})"
  else
    if [ -n "$CUSTOM_PORT" ]; then
      set_env_val "$INSTALL_DIR/.env" "PORT" "$CUSTOM_PORT"
      ok "Updated PORT=${CUSTOM_PORT} in existing .env"
    else
      ok "Existing .env preserved."
    fi
  fi

  install_cli_shortcut

  if [ "$START_CONTAINER" = "true" ]; then
    info "Pulling latest image and starting container..."
    (cd "$INSTALL_DIR" && $COMPOSE_CMD pull && $COMPOSE_CMD up -d)

    local final_port server_ip
    final_port="$(get_env_val "$INSTALL_DIR/.env" "PORT" "3080")"
    server_ip="$(detect_server_ip)"

    echo ""
    echo "=================================================="
    if [ "$was_installed" = "true" ]; then
      ok "CryptoSpike Client updated successfully!"
    else
      ok "CryptoSpike Client installed successfully!"
    fi
    echo "  Directory : ${INSTALL_DIR}"
    echo "  Dashboard : http://${server_ip}:${final_port}"
    echo "  Config    : ${INSTALL_DIR}/.env"
    echo ""
    local cli_hint="${CLI_INSTALLED_CMD:-cryptospike}"
    if [ "$DIR_EXPLICIT" = "false" ]; then
      echo "Run '${cli_hint}' anytime to open the management menu."
    else
      echo "Manage this instance with:"
      echo "  ${cli_hint} --dir ${INSTALL_DIR}"
    fi
    echo "=================================================="
  else
    ok "Configuration ready at ${INSTALL_DIR} (--no-start mode)."
  fi
}

do_update() {
  require_installed
  check_prerequisites "true"
  download_configs "$INSTALL_DIR"
  ok "Existing .env preserved."
  info "Pulling latest image and recreating container..."
  (cd "$INSTALL_DIR" && $COMPOSE_CMD pull && $COMPOSE_CMD up -d)
  local final_port server_ip
  final_port="$(get_env_val "$INSTALL_DIR/.env" "PORT" "3080")"
  server_ip="$(detect_server_ip)"
  ok "CryptoSpike Client updated! Dashboard: http://${server_ip}:${final_port}"
}

do_status() {
  require_installed
  check_prerequisites "true"
  local final_port server_ip
  final_port="$(get_env_val "$INSTALL_DIR/.env" "PORT" "3080")"
  server_ip="$(detect_server_ip)"
  echo "Directory : ${INSTALL_DIR}"
  echo "Dashboard : http://${server_ip}:${final_port}"
  echo ""
  (cd "$INSTALL_DIR" && $COMPOSE_CMD ps)
}

do_logs() {
  require_installed
  check_prerequisites "true"
  if is_interactive; then
    info "Showing last 50 log lines (Ctrl+C to exit)..."
    (cd "$INSTALL_DIR" && $COMPOSE_CMD logs --tail=50 -f) || true
  else
    (cd "$INSTALL_DIR" && $COMPOSE_CMD logs --tail=50)
  fi
}

do_container_ctrl() {
  local action="$1"
  require_installed
  check_prerequisites "true"
  info "Running: ${COMPOSE_CMD} ${action}..."
  (cd "$INSTALL_DIR" && $COMPOSE_CMD "$action")
  ok "Container ${action} completed."
}

do_reset_password() {
  require_installed
  check_prerequisites "true"

  local admin_user="${ADMIN_USERNAME:-}"
  local new_pass="${NEW_PASSWORD:-}"
  local confirm_pass=""

  if [ -z "$new_pass" ]; then
    if ! is_interactive; then
      error "Set NEW_PASSWORD environment variable when running reset-password non-interactively."
    fi
    echo ""
    echo -e "${BOLD}--- Reset Admin Password ---${NC}"
    prompt_read "Admin username (leave empty for primary Admin)" admin_user ""
    prompt_secret "New password (min. 6 characters)" new_pass
    if [ "${#new_pass}" -lt 6 ]; then
      error "Password must be at least 6 characters."
    fi
    prompt_secret "Confirm new password" confirm_pass
    if [ "$new_pass" != "$confirm_pass" ]; then
      error "Passwords do not match."
    fi
  elif [ "${#new_pass}" -lt 6 ]; then
    error "Password must be at least 6 characters."
  fi

  info "Updating Admin password inside container..."
  (
    cd "$INSTALL_DIR" && \
    $COMPOSE_CMD exec -T \
      -e NEW_PASSWORD="$new_pass" \
      -e ADMIN_USERNAME="$admin_user" \
      client sh -c 'cd /app/server && npx tsx src/scripts/reset-password.ts'
  )
  ok "Admin password reset complete."
}

do_edit_env() {
  require_installed
  local editor="${EDITOR:-}"
  if [ -z "$editor" ]; then
    if command -v nano >/dev/null 2>&1; then
      editor="nano"
    elif command -v vi >/dev/null 2>&1; then
      editor="vi"
    else
      error "No text editor found (nano/vi). Edit ${INSTALL_DIR}/.env manually."
    fi
  fi
  "$editor" "$INSTALL_DIR/.env" <"$TTY_INPUT"
  if is_interactive && prompt_confirm "Restart container to apply .env changes?" "Y"; then
    do_container_ctrl "up -d" 2>/dev/null || (cd "$INSTALL_DIR" && check_prerequisites "true" && $COMPOSE_CMD up -d)
    ok "Container restarted with updated .env."
  fi
}

do_uninstall() {
  require_installed
  check_prerequisites "true"

  local remove_volumes="false"
  local remove_dir="false"

  if is_interactive; then
    echo ""
    echo -e "${BOLD}--- Uninstall CryptoSpike Client ---${NC}"
    warn "Target directory: ${INSTALL_DIR}"
    if ! prompt_confirm "Stop and remove the CryptoSpike container?" "N"; then
      info "Uninstall cancelled."
      return 0
    fi
    if prompt_confirm "Also DELETE the SQLite database volume (all settings & trade history will be lost)?" "N"; then
      remove_volumes="true"
    fi
    if prompt_confirm "Also delete the installation directory (${INSTALL_DIR})?" "N"; then
      remove_dir="true"
    fi
  fi

  info "Stopping and removing container..."
  if [ "$remove_volumes" = "true" ]; then
    (cd "$INSTALL_DIR" && $COMPOSE_CMD down -v)
  else
    (cd "$INSTALL_DIR" && $COMPOSE_CMD down)
  fi

  if [ -f "$INSTALL_BIN_DIR/cryptospike" ] && [ -w "$INSTALL_BIN_DIR" ]; then
    if [ ! -f "$CONFIG_REF_FILE" ] || [ "$(head -n 1 "$CONFIG_REF_FILE" 2>/dev/null || true)" = "$INSTALL_DIR" ]; then
      rm -f "$INSTALL_BIN_DIR/cryptospike" "$CONFIG_REF_FILE" 2>/dev/null || true
    fi
  fi

  if [ "$remove_dir" = "true" ]; then
    rm -rf "$INSTALL_DIR"
    ok "Removed installation directory: ${INSTALL_DIR}"
  else
    ok "Installation directory kept at: ${INSTALL_DIR}"
  fi

  ok "CryptoSpike Client uninstalled."
}

# --- Interactive Menus ---
show_install_menu() {
  echo ""
  echo "=================================================="
  echo -e "         ${BOLD}CryptoSpike Client Installer${NC}"
  echo "=================================================="
  echo ""
  echo "Select installation mode:"
  echo "  1) Quick Install (Recommended)"
  echo "  2) Custom / Multi-Instance Install"
  echo "  0) Cancel"
  echo ""
  local choice=""
  prompt_read "Choice" choice "1"
  case "$choice" in
    1) do_install_flow "quick" ;;
    2) do_install_flow "custom" ;;
    0) info "Cancelled."; exit 0 ;;
    *) error "Invalid choice: ${choice}" ;;
  esac
}

show_manager_menu() {
  local cur_port
  cur_port="$(get_env_val "$INSTALL_DIR/.env" "PORT" "3080")"
  while true; do
    echo ""
    echo "=================================================="
    echo -e "          ${BOLD}CryptoSpike Client Manager${NC}"
    echo "  Directory : ${INSTALL_DIR}"
    echo "  Port      : ${cur_port}"
    echo "=================================================="
    echo ""
    echo "  1) Update Bot (latest image)"
    echo "  2) Status & Logs"
    echo "  3) Restart / Start / Stop Bot"
    echo "  4) Reset Admin Password"
    echo "  5) Edit Configuration (.env)"
    echo "  6) Install New Instance (Custom)"
    echo "  7) Uninstall"
    echo "  0) Exit"
    echo ""
    local choice=""
    prompt_read "Choice [0-7]" choice "0"
    case "$choice" in
      1) do_update ;;
      2)
        do_status
        if prompt_confirm "View live logs?" "N"; then
          do_logs
        fi
        ;;
      3)
        echo "  a) Restart   b) Start   c) Stop"
        local sub=""
        prompt_read "Action" sub "a"
        case "$sub" in
          a|A) do_container_ctrl "restart" ;;
          b|B) do_container_ctrl "start" ;;
          c|C) do_container_ctrl "stop" ;;
          *) warn "Invalid action." ;;
        esac
        ;;
      4) do_reset_password ;;
      5) do_edit_env; cur_port="$(get_env_val "$INSTALL_DIR/.env" "PORT" "3080")" ;;
      6) do_install_flow "custom" ;;
      7) do_uninstall; break ;;
      0) break ;;
      *) warn "Invalid choice: ${choice}" ;;
    esac
  done
}

# --- Main Dispatch ---
case "$COMMAND" in
  install)
    if is_interactive; then
      show_install_menu
    else
      do_install_flow "quick"
    fi
    ;;
  update)         do_update ;;
  status)         do_status ;;
  logs)           do_logs ;;
  start)          do_container_ctrl "start" ;;
  stop)           do_container_ctrl "stop" ;;
  restart)        do_container_ctrl "restart" ;;
  reset-password) do_reset_password ;;
  edit-env)       do_edit_env ;;
  uninstall)      do_uninstall ;;
  "")
    if is_interactive; then
      if is_installed; then
        show_manager_menu
      else
        show_install_menu
      fi
    else
      do_install_flow "quick"
    fi
    ;;
esac
