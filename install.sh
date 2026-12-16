#!/usr/bin/env bash
set -euo pipefail

# ==========================================================
# CryptoSpike Client - One-Line Installer / Updater
# Menggunakan pre-built Docker image dari GHCR (tanpa compile di VPS)
# ==========================================================

REPO_OWNER="bozid95"
REPO_NAME="cryptospike-client"
BRANCH="${BRANCH:-main}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/cryptospike-client}"
START_CONTAINER="${START_CONTAINER:-true}"

if [ -t 1 ]; then
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  NC='\033[0m'
else
  RED='' GREEN='' YELLOW='' BLUE='' NC=''
fi

info()  { echo -e "${BLUE}[INFO]${NC} $*"; }
ok()    { echo -e "${GREEN}[OK]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

usage() {
  cat <<EOF
CryptoSpike Client Installer

Opsi:
  --dir <path>      Direktori instalasi (default: \$HOME/cryptospike-client)
  --branch <name>   Branch GitHub sumber konfigurasi (default: main)
  --no-start        Unduh file konfigurasi saja tanpa menjalankan docker compose
  -h, --help        Tampilkan bantuan ini
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dir)
      [ $# -ge 2 ] || error "Opsi --dir membutuhkan argumen path."
      INSTALL_DIR="$2"
      shift 2
      ;;
    --branch)
      [ $# -ge 2 ] || error "Opsi --branch membutuhkan argumen nama branch."
      BRANCH="$2"
      shift 2
      ;;
    --no-start)
      START_CONTAINER="false"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      error "Opsi tidak dikenal: $1 (gunakan --help untuk melihat opsi)"
      ;;
  esac
done

# 1. Cek dependensi dasar (cukup curl, tanpa git/tar)
command -v curl >/dev/null 2>&1 || error "Perintah 'curl' tidak ditemukan. Silakan install 'curl' terlebih dahulu."

# 2. Cek Docker & Docker Compose jika akan menjalankan container
COMPOSE_CMD=""
if [ "$START_CONTAINER" = "true" ]; then
  command -v docker >/dev/null 2>&1 || error "Docker tidak ditemukan. Install Docker terlebih dahulu: https://docs.docker.com/engine/install/"

  if docker compose version >/dev/null 2>&1; then
    COMPOSE_CMD="docker compose"
  elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE_CMD="docker-compose"
  else
    error "Docker Compose tidak ditemukan. Pastikan plugin 'docker compose' atau 'docker-compose' sudah terpasang."
  fi
fi

# 3. Unduh docker-compose.yml & .env.example ke direktori sementara terlebih dahulu
RAW_BASE_URL="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${BRANCH}"
TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

info "Mengunduh konfigurasi CryptoSpike Client (branch: ${BRANCH})..."
curl -fsSL "${RAW_BASE_URL}/docker-compose.yml" -o "$TMP_DIR/docker-compose.yml" || error "Gagal mengunduh docker-compose.yml"
curl -fsSL "${RAW_BASE_URL}/.env.example" -o "$TMP_DIR/.env.example" || error "Gagal mengunduh .env.example"

# 4. Salin ke direktori instalasi
IS_UPDATE="false"
if [ -d "$INSTALL_DIR" ] && [ -f "$INSTALL_DIR/docker-compose.yml" ]; then
  IS_UPDATE="true"
  info "Instalasi lama terdeteksi di ${INSTALL_DIR}. Memperbarui konfigurasi..."
else
  info "Menyiapkan direktori instalasi di ${INSTALL_DIR}..."
fi

mkdir -p "$INSTALL_DIR"
cp "$TMP_DIR/docker-compose.yml" "$INSTALL_DIR/docker-compose.yml"
cp "$TMP_DIR/.env.example" "$INSTALL_DIR/.env.example"

# 5. Siapkan file .env tanpa menimpa konfigurasi yang sudah ada
if [ ! -f "$INSTALL_DIR/.env" ]; then
  cp "$INSTALL_DIR/.env.example" "$INSTALL_DIR/.env"
  ok "File .env dibuat dari .env.example"
else
  ok "File .env yang sudah ada dipertahankan."
fi

# 6. Pull image pre-built & jalankan container
if [ "$START_CONTAINER" = "true" ]; then
  info "Mengunduh image terbaru dan menjalankan container..."
  cd "$INSTALL_DIR"
  $COMPOSE_CMD pull
  $COMPOSE_CMD up -d

  PORT_VAL="$(grep -E '^PORT=' "$INSTALL_DIR/.env" 2>/dev/null | head -n 1 | cut -d'=' -f2- | tr -d '[:space:]' || true)"
  PORT_VAL="${PORT_VAL:-3080}"
  SERVER_IP="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  SERVER_IP="${SERVER_IP:-localhost}"

  echo ""
  if [ "$IS_UPDATE" = "true" ]; then
    ok "CryptoSpike Client berhasil diperbarui!"
  else
    ok "CryptoSpike Client berhasil diinstal!"
  fi
  echo -e "  Direktori : ${INSTALL_DIR}"
  echo -e "  Dashboard : http://${SERVER_IP}:${PORT_VAL}"
  echo -e "  Edit .env : ${INSTALL_DIR}/.env"
else
  ok "Konfigurasi CryptoSpike Client siap di ${INSTALL_DIR} (mode --no-start)."
fi
