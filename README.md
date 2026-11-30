# Nyanpass rel_backend — One-line Installer

Cài đặt tự động **Nyanpass `rel_backend`** trên VPS Debian/Ubuntu **amd64**. Không cần aaPanel, không cấu hình Nginx/SSL thủ công.

- Caddy tự xin TLS (Let's Encrypt), reverse proxy `/api/*`, phục vụ SPA.
- systemd chạy user riêng `nyan`, có hardening.
- Tự tải frontend/static từ manifest chính thức.
- Tự migrate DB và tạo tài khoản admin.

---

## Cài đặt

```bash
curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nyanpass-installer/main/install.sh | bash -s -- --domain=YOUR_DOMAIN
```

Thay **`YOUR_DOMAIN`** bằng domain đã trỏ A record về IP VPS. Ví dụ:

```bash
curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nyanpass-installer/main/install.sh | bash -s -- --domain=relay.example.com
```

Chạy bằng `root` trên VPS sạch. Script không hỏi gì (an toàn khi pipe).

---

## Binary

Script tải binary từ **GitHub Release của repo này**:

```
https://github.com/g9m2bf684v-ai/nyanpass-installer/releases/download/v1/rel_backend_20261022
```

Để lệnh trên chạy được, cần:

1. Vào tab **Releases** → **Draft a new release**.
2. Tag: **`v1`**.
3. Upload file binary với tên chính xác: **`rel_backend_20261022`**.
4. **Publish release**.

Nếu host binary ở nơi khác (Cloudflare R2, S3…), sửa một dòng trong `install.sh`:

```bash
DEFAULT_BINARY_URL="https://..."
```

Hoặc truyền trực tiếp:

```bash
... | bash -s -- --domain=YOUR_DOMAIN --binary-url=https://...
```

Dùng binary có sẵn trên VPS (offline):

```bash
... | bash -s -- --domain=YOUR_DOMAIN --binary=/root/rel_backend_20261022
```

### Kiểm tra SHA-256

Mặc định script so với:

```
83154f74699690a8730778adfb30c86c6644091e18a9f0a4591bf92ba963f9f0
```

Nếu binary của bạn khác:

```bash
--sha=<sha256-cua-ban>
# hoặc bỏ qua (không khuyến nghị):
--skip-verify
```

---

## Yêu cầu

| Mục | Giá trị |
|---|---|
| OS | Debian 12/13, Ubuntu 22.04/24.04 |
| CPU | **x86_64/amd64** (không hỗ trợ arm64) |
| RAM | ≥ 1 GB |
| Domain | A record → IP VPS |
| Port | 22, 80, 443 mở |

---

## Tuỳ chọn

| Flag | Ý nghĩa |
|---|---|
| `--domain=DOMAIN` | **Bắt buộc**. Domain đã trỏ về VPS |
| `--email=EMAIL` | Email Let's Encrypt |
| `--binary-url=URL` | Nguồn tải binary |
| `--binary=/path` | Dùng binary local |
| `--sha=HASH` | SHA-256 mong đợi |
| `--skip-verify` | Bỏ kiểm tra SHA-256 |
| `--no-caddy` | Không cài/cấu hình Caddy |
| `--firewall` | Bật ufw (22/80/443) |
| `--force-frontend` | Tải lại `public/` + `static/` |
| `-h`, `--help` | Trợ giúp |

---

## Script làm gì?

1. Kiểm tra root + `x86_64`, cài `curl unzip chrony gnupg sqlite3`.
2. Bật đồng bộ giờ (`chrony`).
3. Tạo user `nyan` + `/opt/backend`.
4. Tải binary, verify SHA-256.
5. Tải `public-*.zip` + `static-*.zip` từ manifest chính thức.
6. Tạo `config.yml` (`sqlite3://data.db`, listen `127.0.0.1:18888`).
7. `MIGRATE=1 ADMIN=admin`, log `/root/nyanpass-init.log`.
8. systemd `nyanpass` (non-root, hardening, `TimeoutStopSec=10`).
9. Caddy + TLS + `handle /api/*` + `Cache-Control: no-store`.
10. In URL + tài khoản admin.

---

## Sau khi cài

```bash
systemctl status nyanpass
ss -lntp | grep 18888
cat /root/nyanpass-init.log        # mật khẩu admin
journalctl -u nyanpass -f
```

Cloudflare (khuyến nghị):

1. **SSL/TLS → Full (strict)**
2. **Always Use HTTPS → ON**
3. **Cache Rule**: bypass `URI Path starts with /api/`
4. **Rocket Loader → OFF**
5. **Purge Everything**

Kiểm tra:

```bash
curl -s https://YOUR_DOMAIN/api/v1/guest/kv/site_info
# {"code":0,"data":"","msg":""}
```

---

## Bảo mật

- `curl | bash` chạy code từ Internet. Nên ghim commit:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nyanpass-installer/<COMMIT_SHA>/install.sh | bash -s -- --domain=...
  ```
- Hoặc tải về đọc trước:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nyanpass-installer/main/install.sh -o install.sh
  less install.sh
  sudo bash install.sh --domain=YOUR_DOMAIN
  ```
- Không mở `18888` ra Internet; chỉ Caddy truy cập.
- Chạy user `nyan`, không root.

---

## Gỡ cài đặt

```bash
systemctl disable --now nyanpass
rm -f /etc/systemd/system/nyanpass.service
rm -rf /opt/backend
# Caddy: xoá site block trong /etc/caddy/Caddyfile rồi systemctl reload caddy
```
