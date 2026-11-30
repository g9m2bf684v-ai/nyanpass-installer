# Nyanpass rel_backend — One-line Installer

Script cài đặt tự động **Nyanpass `rel_backend`** trên VPS Linux (Debian/Ubuntu, amd64), không cần aaPanel, không cấu hình Nginx/SSL thủ công.

- Caddy tự xin TLS (Let's Encrypt), tự reverse proxy `/api/*` và phục vụ SPA.
- systemd chạy user riêng, có hardening.
- Tự tải frontend/static từ manifest chính thức.
- Tự migrate DB và tạo tài khoản admin.

> Repo **không chứa binary**. Bạn tự cung cấp nguồn binary (xem mục *Binary* bên dưới) và tự chịu trách nhiệm về bản quyền.

---

## Cài trong 1 dòng

```bash
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/install.sh | bash -s -- --domain=relay.example.com
```

Ví dụ:

```bash
curl -fsSL https://raw.githubusercontent.com/zhuanz/nyanpass-installer/main/install.sh | bash -s -- --domain=relay.example.com
```

Script **không hỏi gì**, phù hợp để pipe. Chạy bằng `root` trên VPS sạch.

---

## Yêu cầu

| Mục | Giá trị |
|---|---|
| OS | Debian 12/13, Ubuntu 22.04/24.04 |
| CPU | **x86_64/amd64** (không hỗ trợ arm64) |
| RAM | ≥ 1 GB |
| Domain | A record → IP VPS |
| Port | 22, 80, 443 mở |
| Cloudflare | SSL/TLS = **Full (strict)**, Always Use HTTPS = ON |

---

## Binary — nguồn tải

Script cần một URL công khai tới binary `rel_backend` (hoặc file zip chứa nó).

**Cách 1 — GitHub Release (public repo):**

```bash
gh release upload v1 rel_backend_20261022    # hoặc upload qua web
# URL dạng:
# https://github.com/<USER>/<REPO>/releases/download/v1/rel_backend_20261022
```

**Cách 2 — Cloudflare R2 / S3 / object storage:** upload rồi lấy public URL.

Sau đó chọn 1 trong 2:

```bash
# a) sửa DEFAULT_BINARY_URL trong install.sh (khuyến nghị, để one-liner chỉ cần domain)
DEFAULT_BINARY_URL="https://github.com/<USER>/<REPO>/releases/download/v1/rel_backend_20261022"

# b) truyền trực tiếp
curl ... | bash -s -- --domain=relay.example.com \
  --binary-url=https://github.com/<USER>/<REPO>/releases/download/v1/rel_backend_20261022
```

Hoặc dùng binary có sẵn trên VPS (offline):

```bash
--binary=/root/rel_backend_20261022
```

### Kiểm tra toàn vẹn

Mặc định script so SHA-256 với hằng số `EXPECTED_SHA`. Nếu bạn dùng binary khác:

```bash
--sha=<sha256-cua-ban>
# hoặc bỏ qua (không khuyến nghị):
--skip-verify
```

---

## Tuỳ chọn đầy đủ

| Flag | Ý nghĩa |
|---|---|
| `--domain=DOMAIN` | **Bắt buộc**. Domain đã trỏ về VPS |
| `--email=EMAIL` | Email đăng ký Let's Encrypt |
| `--binary-url=URL` | Nguồn tải binary |
| `--binary=/path` | Dùng binary local (offline) |
| `--sha=HASH` | SHA-256 mong đợi |
| `--skip-verify` | Bỏ kiểm tra SHA-256 |
| `--no-caddy` | Không cài/cấu hình Caddy (API-only) |
| `--firewall` | Bật ufw (22/80/443) |
| `--force-frontend` | Tải lại `public/` + `static/` |
| `-h`, `--help` | Trợ giúp |

---

## Script làm gì?

1. Kiểm tra root + `x86_64`, cài `curl unzip chrony gnupg sqlite3`.
2. Bật đồng bộ thời gian (panel rất nhạy cảm với lệch giờ).
3. Tạo user hệ thống `nyan` + `/opt/backend`.
4. Tải/ cài binary, verify SHA-256.
5. Tải `public-*.zip` + `static-*.zip` từ manifest chính thức (bỏ qua zip backend).
6. Tạo `config.yml` (`sqlite3://data.db`, listen `127.0.0.1:18888`).
7. `MIGRATE=1 ADMIN=admin` lần đầu, lưu log `/root/nyanpass-init.log`.
8. systemd `nyanpass` (non-root, hardening, `TimeoutStopSec=10`).
9. Caddy + TLS + reverse proxy `/api/*` (thêm `Cache-Control: no-store` cho API).
10. In URL + tài khoản admin.

---

## Sau khi cài

```bash
systemctl status nyanpass
ss -lntp | grep 18888
journalctl -u nyanpass -f
cat /root/nyanpass-init.log        # mật khẩu admin
```

Cloudflare:

1. **SSL/TLS → Full (strict)**
2. **Always Use HTTPS → ON**
3. **Cache Rule**: bypass `URI Path starts with /api/`
4. **Rocket Loader → OFF**
5. **Purge Everything**

Kiểm tra:

```bash
curl -s https://relay.example.com/api/v1/guest/kv/site_info
# {"code":0,"data":"","msg":""}
```

---

## Bảo mật

- `curl | bash` chạy code từ Internet — nên **ghim commit** thay vì `main`:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/<COMMIT_SHA>/install.sh | bash -s -- --domain=...
  ```
- Đọc script trước khi chạy:
  ```bash
  curl -fsSL .../install.sh -o install.sh && less install.sh && sudo bash install.sh --domain=...
  ```
- Không mở `18888` ra Internet; chỉ Caddy được truy cập.
- Chạy user `nyan`, không root.

---

## Gỡ cài đặt

```bash
systemctl disable --now nyanpass
rm -f /etc/systemd/system/nyanpass.service
rm -rf /opt/backend
# Caddy: xoá site block trong /etc/caddy/Caddyfile rồi systemctl reload caddy
```
