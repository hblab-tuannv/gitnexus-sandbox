#!/usr/bin/env bash
# Kiểm tra tất cả prerequisites và báo cáo security posture.
# Chạy một lần trước khi dùng index.sh và mcp-configs/.
# Tương thích: macOS, Linux, Windows Git Bash.
set -euo pipefail

PASS=0; WARN=0; FAIL=0

ok()   { echo "  [OK]   $*"; PASS=$((PASS+1)); }
warn() { echo "  [WARN] $*"; WARN=$((WARN+1)); }
fail() { echo "  [FAIL] $*"; FAIL=$((FAIL+1)); }

echo "================================================================"
echo " GitNexus Security Setup Check"
echo "================================================================"

# ── 1. python3 ──────────────────────────────────────────────────
echo ""
echo "[1/5] python3"

if command -v python3 &>/dev/null; then
  PY_VER=$(python3 --version 2>&1 | grep -oE '[0-9]+\.[0-9]+' | head -1)
  ok "python3 $PY_VER có sẵn."
else
  warn "python3 không tìm thấy — cần thiết để patch registry và cập nhật editor config."
  echo "         Windows : https://www.python.org/downloads/"
  echo "         macOS   : brew install python3  (hoặc: xcode-select --install)"
  echo "         Linux   : sudo apt install python3"
fi

# ── 2. Docker ──────────────────────────────────────────────────
echo ""
echo "[2/5] Docker"

if ! command -v docker &>/dev/null; then
  fail "docker không tìm thấy."
  echo "       Cài tại: https://docs.docker.com/get-docker/"
else
  DOCKER_VER=$(docker --version | grep -oE '[0-9]+\.[0-9]+' | head -1)
  if docker info &>/dev/null; then
    ok "Docker $DOCKER_VER đang chạy."
  else
    fail "Docker $DOCKER_VER đã cài nhưng daemon không chạy."
  fi
fi

# ── 2. Docker image (local build) ────────────────────────────────────
echo ""
echo "[3/5] Docker image (gitnexus-secure:latest)"

if ! command -v docker &>/dev/null || ! docker info &>/dev/null 2>&1; then
  warn "Bỏ qua — Docker không chạy."
elif docker image inspect "gitnexus-secure:latest" &>/dev/null; then
  IMAGE_DATE=$(docker image inspect gitnexus-secure:latest \
    --format '{{.Created}}' 2>/dev/null | cut -c1-10 || echo "unknown")
  ok "Image gitnexus-secure:latest đã có (built: $IMAGE_DATE)."
else
  warn "Image gitnexus-secure:latest chưa build."
  echo "       Chạy: docker build -t gitnexus-secure:latest ."
fi

# ── 3. gVisor ─────────────────────────────────────────────────────────
echo ""
echo "[4/5] gVisor (kernel-level isolation)"

if ! command -v docker &>/dev/null || ! docker info &>/dev/null 2>&1; then
  warn "Bỏ qua kiểm tra gVisor — Docker không chạy."
elif docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"runsc"'; then
  ok "gVisor (runsc) đã được đăng ký với Docker."
  echo "       Container escape CVE sẽ bị chặn ở tầng kernel."
else
  warn "gVisor chưa cài — index.sh sẽ dùng runc (ít bảo mật hơn)."
  echo ""
  echo "       Cài gVisor (Linux):"
  echo "         curl -fsSL https://gvisor.dev/archive.key | sudo gpg --dearmor -o /usr/share/keyrings/gvisor-archive-keyring.gpg"
  echo "         echo 'deb [arch=amd64 signed-by=/usr/share/keyrings/gvisor-archive-keyring.gpg] https://storage.googleapis.com/gvisor/releases release main' | sudo tee /etc/apt/sources.list.d/gvisor.list"
  echo "         sudo apt update && sudo apt install runsc"
  echo "         sudo runsc install && sudo systemctl reload docker"
  echo ""
  echo "       macOS/Windows Docker Desktop:"
  echo "         gVisor không hỗ trợ trực tiếp — VM đã cung cấp kernel isolation."
  echo "         Trên Docker Desktop, container chạy trong Linux VM nên rủi ro thấp hơn."
fi

# ── 4. Registry gitnexus ──────────────────────────────────────────────
echo ""
echo "[5/5] Registry (~/.gitnexus-secure/registry.json)"

REGISTRY="$HOME/.gitnexus-secure/registry.json"
if [[ ! -f "$REGISTRY" ]]; then
  warn "Registry chưa có — chạy index.sh để index project đầu tiên."
elif python3 -c "
import json, sys
data = json.load(open('$REGISTRY'))
if not data: sys.exit(1)
for r in data: print(f\"  - {r.get('name','?')} → {r.get('storagePath','?')}\")
" 2>/dev/null; then
  ok "Registry hợp lệ (xem danh sách trên)."
else
  warn "Registry rỗng hoặc không hợp lệ."
fi

# ── Tổng kết ──────────────────────────────────────────────────────────
echo ""
echo "================================================================"
echo " Kết quả: $PASS OK  |  $WARN WARN  |  $FAIL FAIL"
echo "================================================================"

if [[ $FAIL -gt 0 ]]; then
  echo " Có lỗi nghiêm trọng. Giải quyết FAIL trước khi chạy index.sh."
  exit 1
elif [[ $WARN -gt 0 ]]; then
  echo " Có cảnh báo. Hệ thống vẫn hoạt động nhưng bảo mật chưa tối ưu."
  echo " Khuyến nghị: cài gVisor để đạt bảo mật tốt nhất."
  exit 0
else
  echo " Tất cả kiểm tra qua. Hệ thống đã sẵn sàng."
  echo " Bước tiếp theo: ./scripts/index.sh <project_dir>"
  exit 0
fi
