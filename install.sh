#!/usr/bin/env bash
# =============================================================================
#  Nyanpass rel_backend - one-line installer cho Debian/Ubuntu amd64
#
#  Cách dùng:
#    curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nyanpass-installer/main/install.sh \
#      | bash -s -- --domain=YOUR_DOMAIN
#
#  Tuỳ chọn:
#    --domain=DOMAIN        (bắt buộc) tên miền đã trỏ về VPS
#    --email=EMAIL          email cho Let's Encrypt (tuỳ chọn)
#    --binary-url=URL       nguồn tải binary (mặc định DEFAULT_BINARY_URL)
#    --binary=/path         dùng binary có sẵn trên máy (offline)
#    --sha=HASH             SHA-256 mong đợi (mặc định hằng số bên dưới)
#    --skip-verify          bỏ qua kiểm tra SHA-256 (không khuyến nghị)
#    --no-caddy             không cài/ cấu hình Caddy
#    --firewall             bật ufw (22/80/443)
#    --force-frontend       tải lại public/ + static/ kể cả khi đã có
#    -h | --help            trợ giúp
#
#  Biến môi trường:
#    BINARY_URL             tương đương --binary-url
#
#  Lưu ý: chạy bằng root trên VPS sạch. Script không hỏi gì (an toàn khi pipe).
# =============================================================================
set -Eeuo pipefail

# ------------------------------ CẤU HÌNH ------------------------------------
SVC="nyanpass"
RUN_USER="nyan"
INSTALL_DIR="/opt/backend"
LISTEN_ADDR="127.0.0.1:18888"
EXPECTED_SHA="83154f74699690a8730778adfb30c86c6644091e18a9f0a4591bf92ba963f9f0"

# Nguồn binary (GitHub Release của repo này).
# Nếu host ở nơi khác (R2/S3), chỉ cần đổi URL bên dưới.
DEFAULT_BINARY_URL="https://github.com/g9m2bf684v-ai/nyanpass-installer/releases/download/v1/rel_backend_20261022"

# ------------------------------ THAM SỐ -------------------------------------
DOMAIN=""
EMAIL=""
BINARY_URL="${BINARY_URL:-}"
BINARY_PATH=""
SHA="$EXPECTED_SHA"
SKIP_VERIFY=0
NO_CADDY=0
ENABLE_FW=0
FORCE_FRONTEND=0

usage() {
  sed -n '2,30p' "$0" 2>/dev/null || cat <<'EOF'
Nyanpass one-line installer.
  --domain=DOMAIN   (bắt buộc)
  --email=EMAIL
  --binary-url=URL | --binary=/path
  --sha=HASH | --skip-verify
  --no-caddy | --firewall | --force-frontend
EOF
}

for arg in "$@"; do
  case "$arg" in
    --domain=*)        DOMAIN="${arg#*=}" ;;
    --email=*)         EMAIL="${arg#*=}" ;;
    --binary-url=*)    BINARY_URL="${arg#*=}" ;;
    --binary=*)        BINARY_PATH="${arg#*=}" ;;
    --sha=*)           SHA="${arg#*=}" ;;
    --skip-verify)     SKIP_VERIFY=1 ;;
    --no-caddy)        NO_CADDY=1 ;;
    --firewall)        ENABLE_FW=1 ;;
    --force-frontend)  FORCE_FRONTEND=1 ;;
    -h|--help)         usage; exit 0 ;;
    *) echo "Tham số không hợp lệ: $arg" >&2; usage; exit 2 ;;
  esac
done

# ------------------------------ LOG -----------------------------------------
log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
trap 'printf "\033[1;31m[x]\033[0m Lỗi tại dòng %s\n" "$LINENO" >&2' ERR

# ------------------------------ TIỀN KIỂM TRA -------------------------------
[ "$(id -u)" -eq 0 ] || die "Phải chạy bằng root."
[ -n "$DOMAIN" ] || die "Thiếu --domain. Ví dụ: --domain=relay.example.com"
[[ "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]{2,}$ ]] \
  || die "Domain không hợp lệ: $DOMAIN"

case "$(uname -m)" in
  x86_64|amd64) ARCH="amd64" ;;
  *) die "Binary chỉ hỗ trợ x86_64/amd64 (máy này: $(uname -m))." ;;
esac

if [ -z "$BINARY_PATH" ] && [ -z "$BINARY_URL" ]; then
  BINARY_URL="$DEFAULT_BINARY_URL"
fi
if [ -z "$BINARY_PATH" ] && [ -z "$BINARY_URL" ]; then
  die "Chưa có nguồn binary. Dùng --binary-url=... hoặc --binary=/path,
hoặc sửa DEFAULT_BINARY_URL trong install.sh."
fi
[ -z "$BINARY_PATH" ] || [ -f "$BINARY_PATH" ] || die "Không thấy file: $BINARY_PATH"

# ------------------------------ DEPENDENCY ----------------------------------
log "Cài dependency..."
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
export APT_LISTCHANGES_FRONTEND=none
apt-get update -qq </dev/null
apt-get install -y -qq curl unzip ca-certificates chrony gnupg sqlite3 </dev/null >/dev/null

log "Bật đồng bộ thời gian (chrony)..."
systemctl enable --now chrony >/dev/null 2>&1 || warn "Không bật được chrony."

# ------------------------------ USER / DIR ----------------------------------
if ! getent group "$RUN_USER" >/dev/null 2>&1; then
  groupadd -r "$RUN_USER"
fi
if ! id "$RUN_USER" >/dev/null 2>&1; then
  log "Tạo user hệ thống '$RUN_USER'..."
  useradd -r -g "$RUN_USER" -s /usr/sbin/nologin -d "$INSTALL_DIR" "$RUN_USER"
fi
mkdir -p "$INSTALL_DIR"

# Dừng service cũ (nếu có) - tránh treo 90s do binary bỏ qua SIGTERM
if systemctl is-active --quiet "$SVC" 2>/dev/null; then
  log "Dừng service $SVC cũ..."
  systemctl stop "$SVC" >/dev/null 2>&1 &
  for _ in $(seq 1 15); do systemctl is-active --quiet "$SVC" || break; sleep 1; done
  systemctl is-active --quiet "$SVC" && systemctl kill -s KILL "$SVC" >/dev/null 2>&1 || true
fi

# ------------------------------ LẤY BINARY ----------------------------------
TMP="$(mktemp -d)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

if [ -n "$BINARY_PATH" ]; then
  log "Dùng binary có sẵn: $BINARY_PATH"
  install -m 0750 -o "$RUN_USER" -g "$RUN_USER" "$BINARY_PATH" "$INSTALL_DIR/rel_backend"
else
  log "Tải binary từ: $BINARY_URL"
  case "$BINARY_URL" in
    *.zip|*.ZIP)
      curl -fL --retry 3 --connect-timeout 20 --max-time 900 -o "$TMP/bin.zip" "$BINARY_URL" \
        || die "Không tải được binary từ $BINARY_URL
Kiểm tra: file đã upload lên Release chưa? Tag/ tên file có đúng không? Repo có public không?"
      unzip -oq "$TMP/bin.zip" -d "$TMP/bin"
      SRC="$(find "$TMP/bin" -type f -name 'rel_backend*' | head -1)"
      [ -n "$SRC" ] || die "Không tìm thấy rel_backend trong file zip."
      ;;
    *)
      SRC="$TMP/rel_backend"
      curl -fL --retry 3 --connect-timeout 20 --max-time 900 -o "$SRC" "$BINARY_URL" \
        || die "Không tải được binary từ $BINARY_URL
Kiểm tra: file đã upload lên Release chưa? Tag/ tên file có đúng không? Repo có public không?"
      ;;
  esac
  [ -s "$SRC" ] || die "File binary rỗng."
  install -m 0750 -o "$RUN_USER" -g "$RUN_USER" "$SRC" "$INSTALL_DIR/rel_backend"
fi

if [ "$SKIP_VERIFY" -eq 0 ]; then
  SUM="$(sha256sum "$INSTALL_DIR/rel_backend" | awk '{print $1}')"
  if [ "$SUM" = "$SHA" ]; then
    log "SHA-256 khớp: $SUM"
  else
    die "SHA-256 KHÔNG khớp!
  mong đợi: $SHA
  thực tế : $SUM
Nếu bạn chủ động dùng binary khác, thêm --sha=$SUM hoặc --skip-verify."
  fi
else
  warn "Bỏ qua kiểm tra SHA-256 (--skip-verify)."
fi

# ------------------------------ FRONTEND ------------------------------------
if [ "$FORCE_FRONTEND" -eq 1 ] || [ ! -f "$INSTALL_DIR/public/index.html" ]; then
  log "Tải frontend (public) + static data từ manifest chính thức..."
  MANIFEST="https://dl.nyafw.com/download/rel_backend_linux_${ARCH}.txt"
  if curl -fsSL --connect-timeout 15 --max-time 60 "$MANIFEST" -o "$TMP/manifest.txt"; then
    while IFS= read -r line; do
      line="${line%$'\r'}"
      [ -z "$line" ] && continue
      case "$line" in
        *rel_backend_linux_*) continue ;;                 # không tải đè binary
        *public-*.zip|*static-*.zip) ;;
        *) continue ;;
      esac
      fn="$(basename "$line")"
      log "  - $fn"
      if curl -fsSL --retry 2 --max-time 300 \
           "https://dl.nyafw.com/download/$line" -o "$TMP/$fn"; then
        unzip -oq "$TMP/$fn" -d "$INSTALL_DIR"
      else
        warn "  Không tải được $fn"
      fi
    done < "$TMP/manifest.txt"
  else
    warn "Không lấy được manifest frontend. Panel sẽ chạy API-only."
    warn "Tải tay public-*.zip + static-*.zip rồi giải nén vào $INSTALL_DIR."
  fi
else
  log "Frontend đã có, bỏ qua (dùng --force-frontend để tải lại)."
fi

chown -R "$RUN_USER:$RUN_USER" "$INSTALL_DIR"
[ -d "$INSTALL_DIR/public" ] && {
  find "$INSTALL_DIR/public" -type d -exec chmod 755 {} + 2>/dev/null || true
  find "$INSTALL_DIR/public" -type f -exec chmod 644 {} + 2>/dev/null || true
}

# ------------------------------ CONFIG --------------------------------------
if [ ! -f "$INSTALL_DIR/config.yml" ]; then
  log "Tạo config.yml..."
  cat > "$INSTALL_DIR/config.yml" <<YAML
database-path: "sqlite3://data.db"
listen: $LISTEN_ADDR
key: "local-build"
YAML
else
  log "Giữ nguyên config.yml hiện có."
fi
chown "$RUN_USER:$RUN_USER" "$INSTALL_DIR/config.yml"
chmod 600 "$INSTALL_DIR/config.yml"

# ------------------------------ MIGRATE -------------------------------------
INIT_LOG="/root/nyanpass-init.log"
if [ ! -f "$INSTALL_DIR/data.db" ]; then
  log "Khởi tạo database + tài khoản admin (MIGRATE=1)..."
  cd "$INSTALL_DIR"
  set +e
  timeout 180 runuser -u "$RUN_USER" -- env HOME="$INSTALL_DIR" \
      MIGRATE=1 ADMIN="admin" ./rel_backend </dev/null > "$INIT_LOG" 2>&1
  RC=$?
  set -e
  [ -f "$INSTALL_DIR/data.db" ] || die "Migrate thất bại (rc=$RC). Xem $INIT_LOG"
  chown -R "$RUN_USER:$RUN_USER" "$INSTALL_DIR"
else
  log "Đã có data.db, bỏ qua migrate."
fi

# ------------------------------ SYSTEMD -------------------------------------
log "Cấu hình systemd..."
cat > "/etc/systemd/system/$SVC.service" <<UNIT
[Unit]
Description=Nyanpass backend (rel_backend)
After=network-online.target chrony.service
Wants=network-online.target

[Service]
Type=simple
User=$RUN_USER
Group=$RUN_USER
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/rel_backend
Restart=always
RestartSec=3
TimeoutStopSec=10
KillSignal=SIGINT

NoNewPrivileges=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectSystem=strict
ProtectHome=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
ReadWritePaths=$INSTALL_DIR
CapabilityBoundingSet=
AmbientCapabilities=
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
LimitNOFILE=65535
MemoryMax=2G
TasksMax=512

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable "$SVC" >/dev/null 2>&1 || true
systemctl restart "$SVC"

log "Chờ backend lắng nghe $LISTEN_ADDR..."
for _ in $(seq 1 20); do
  ss -lnt 2>/dev/null | grep -q "127.0.0.1:18888" && break
  sleep 1
done
ss -lnt | grep -q "127.0.0.1:18888" \
  || die "Backend không lắng nghe. Xem: journalctl -u $SVC -n 100"

# ------------------------------ CADDY ---------------------------------------
if [ "$NO_CADDY" -eq 0 ]; then
  log "Cài Caddy..."
  if ! command -v caddy >/dev/null 2>&1; then
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
      | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
      > /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -qq </dev/null
    apt-get install -y -qq caddy </dev/null >/dev/null
  fi

  log "Ghi Caddyfile cho $DOMAIN..."
  {
    if [ -n "$EMAIL" ]; then printf '{\n\temail %s\n}\n\n' "$EMAIL"; fi
    cat <<CADDY
$DOMAIN {
    encode gzip

    handle /api/* {
        header Cache-Control "no-store"
        reverse_proxy $LISTEN_ADDR
    }

    handle {
        root * $INSTALL_DIR/public
        try_files {path} /index.html
        file_server
    }
}
CADDY
  } > /etc/caddy/Caddyfile

  caddy validate --config /etc/caddy/Caddyfile >/dev/null
  systemctl enable caddy >/dev/null 2>&1 || true
  systemctl reload caddy 2>/dev/null || systemctl restart caddy
else
  warn "Bỏ qua Caddy (--no-caddy)."
fi

# ------------------------------ FIREWALL ------------------------------------
if [ "$ENABLE_FW" -eq 1 ]; then
  log "Cấu hình ufw..."
  apt-get install -y -qq ufw </dev/null >/dev/null
  SSH_PORT="$(echo "${SSH_CONNECTION:-}" | awk '{print $4}')"
  [ -n "${SSH_PORT:-}" ] || SSH_PORT=22
  ufw allow "$SSH_PORT"/tcp >/dev/null
  ufw allow 80/tcp >/dev/null
  ufw allow 443/tcp >/dev/null
  ufw --force enable >/dev/null
  log "ufw: mở $SSH_PORT, 80, 443."
fi

# ------------------------------ KIỂM TRA ------------------------------------
sleep 1
log "Kiểm tra API nội bộ:"
curl -s -o /dev/null -w '    HTTP %{http_code}\n' \
  "http://$LISTEN_ADDR/api/v1/guest/kv/site_info" || true

# ------------------------------ TỔNG KẾT ------------------------------------
ADMIN_USER=""
ADMIN_PASS=""
if [ -f "$INIT_LOG" ]; then
  ADMIN_USER="$(awk '/用户名密码如下/{f=1;next} f&&/msg=/{gsub(/.*msg=/,"");gsub(/"/,"");print;exit}' "$INIT_LOG" 2>/dev/null || true)"
  ADMIN_PASS="$(awk '/用户名密码如下/{f=1;c=0;next} f&&/msg=/{c++; if(c==2){gsub(/.*msg=/,"");gsub(/"/,"");print;exit}}' "$INIT_LOG" 2>/dev/null || true)"
fi

cat <<EOF

==================== HOÀN TẤT ====================
URL          : https://$DOMAIN
Thư mục      : $INSTALL_DIR
Binary       : $INSTALL_DIR/rel_backend
Config       : $INSTALL_DIR/config.yml
Service      : systemctl status|restart|stop $SVC
Log          : journalctl -u $SVC -f
Init log     : $INIT_LOG
EOF

if [ -n "$ADMIN_USER" ] && [ -n "$ADMIN_PASS" ]; then
  echo "Admin        : $ADMIN_USER / $ADMIN_PASS"
  echo "               (đổi mật khẩu ngay sau khi đăng nhập)"
elif [ -f "$INSTALL_DIR/data.db" ]; then
  echo "Admin        : xem $INIT_LOG hoặc dùng -reset-password"
fi

cat <<EOF

Việc cần làm:
  1. Cloudflare: SSL/TLS = Full (strict), Always Use HTTPS = ON,
     Cache Rule: bypass /api/*; Purge cache sau khi cài.
  2. Không mở $LISTEN_ADDR ra Internet.
  3. Backup định kỳ: $INSTALL_DIR/data.db + config.yml
==================================================
EOF
