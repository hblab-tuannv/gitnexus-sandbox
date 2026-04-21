#!/usr/bin/env bash
# Script cài đặt all-in-one GitNexus MCP với đầy đủ security hardening.
# Tự động hóa toàn bộ README: prerequisites → build image → index → config editor.
# Tương thích: macOS, Linux, Windows Git Bash.
#
# Cách dùng:
#   ./scripts/install.sh <project_dir>
#   ./scripts/install.sh /path/to/your/project
set -euo pipefail

# ── Màu sắc terminal ──────────────────────────────────────────────────
if [[ -t 1 ]]; then
  RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'
  CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
else
  RED=''; YELLOW=''; GREEN=''; CYAN=''; BOLD=''; RESET=''
fi

step()  { echo -e "\n${BOLD}${CYAN}══ $* ══${RESET}"; }
ok()    { echo -e "  ${GREEN}[OK]${RESET}   $*"; }
warn()  { echo -e "  ${YELLOW}[WARN]${RESET} $*"; }
fail()  { echo -e "  ${RED}[FAIL]${RESET} $*"; }
info()  { echo -e "         $*"; }
ask()   { echo -e -n "  ${BOLD}${CYAN}?${RESET}  $* "; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PASS=0; WARN=0; FAIL=0

inc_ok()   { PASS=$((PASS+1)); }
inc_warn() { WARN=$((WARN+1)); }
inc_fail() { FAIL=$((FAIL+1)); }

# ── portable_realpath ─────────────────────────────────────────────────
portable_realpath() {
  if command -v realpath &>/dev/null; then
    realpath "$1"
  elif [[ -d "$1" ]]; then
    ( cd "$1" && pwd )
  else
    case "$1" in
      /*) echo "$1" ;;
      *)  echo "$PWD/$1" ;;
    esac
  fi
}

# ── Kiểm tra đối số ───────────────────────────────────────────────────
if [[ $# -lt 1 ]]; then
  echo -e "${RED}Cách dùng: $(basename "$0") <project_dir>${RESET}"
  echo    "  Ví dụ:   $(basename "$0") /path/to/your/project"
  exit 1
fi

PROJECT_DIR="$(portable_realpath "$1")"

if [[ ! -d "$PROJECT_DIR" ]]; then
  fail "Thư mục không tồn tại: $PROJECT_DIR"
  exit 1
fi

echo -e "${BOLD}"
echo "================================================================"
echo "  GitNexus MCP — Secure Install"
echo "  Project : $PROJECT_DIR"
echo "================================================================"
echo -e "${RESET}"

# ── Nhận diện OS ─────────────────────────────────────────────────────
OS="$(uname -s)"
case "$OS" in
  Darwin)  OS_NAME="macOS" ;;
  Linux)   OS_NAME="Linux" ;;
  MINGW*|MSYS*) OS_NAME="Windows Git Bash"
    export MSYS_NO_PATHCONV=1
    export MSYS2_ARG_CONV_EXCL='*'
    ;;
  *)       OS_NAME="$OS" ;;
esac
info "Hệ điều hành: $OS_NAME"

# ════════════════════════════════════════════════════════════════════
step "1/5  Kiểm tra Docker"
# ════════════════════════════════════════════════════════════════════

if ! command -v docker &>/dev/null; then
  fail "docker không tìm thấy."
  info "Cài tại: https://docs.docker.com/get-docker/"
  inc_fail
  echo -e "\n${RED}Docker là bắt buộc. Cài xong rồi chạy lại script.${RESET}"
  exit 1
fi

DOCKER_VER=$(docker --version | grep -oE '[0-9]+\.[0-9]+' | head -1)
if ! docker info &>/dev/null 2>&1; then
  fail "Docker $DOCKER_VER đã cài nhưng daemon không chạy."
  info "Khởi động Docker rồi chạy lại script."
  inc_fail
  exit 1
fi
ok "Docker $DOCKER_VER đang chạy."
inc_ok

# ════════════════════════════════════════════════════════════════════
step "2/5  Build Docker image"
# ════════════════════════════════════════════════════════════════════
# Build local image từ Dockerfile (npm install chạy lúc build, runtime dùng --network=none)
# Ghi chú: ghcr.io/abhigyanpatwari/gitnexus:latest là web UI image, không phải CLI.
# Ta tự build để có ENTRYPOINT gitnexus đúng.

GITNEXUS_VERSION="${GITNEXUS_VERSION:-latest}"
LOCAL_IMAGE="${GITNEXUS_IMAGE:-gitnexus-secure:${GITNEXUS_VERSION}}"

if docker image inspect "$LOCAL_IMAGE" &>/dev/null; then
  ok "Image $LOCAL_IMAGE đã tồn tại — dùng cache."
  inc_ok
else
  info "Building $LOCAL_IMAGE (cần mạng để npm install — chỉ làm 1 lần)..."
  if docker build \
      --build-arg GITNEXUS_VERSION="$GITNEXUS_VERSION" \
      -t "$LOCAL_IMAGE" \
      "$REPO_DIR" 2>&1; then
    ok "Build hoàn thành: $LOCAL_IMAGE"
    inc_ok
  else
    fail "docker build thất bại."
    inc_fail
    exit 1
  fi
fi

# ════════════════════════════════════════════════════════════════════
step "3/5  Kiểm tra gVisor"
# ════════════════════════════════════════════════════════════════════

if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"runsc"'; then
  ok "gVisor (runsc) đã đăng ký — kernel-level isolation sẽ được dùng."
  inc_ok
else
  case "$OS_NAME" in
    macOS|"Windows Git Bash")
      ok "Docker Desktop dùng Linux VM — kernel isolation tương đương gVisor."
      inc_ok
      ;;
    Linux)
      warn "gVisor chưa cài — sẽ dùng runc (ít bảo mật hơn)."
      inc_warn
      info "Cài gVisor để tăng cường bảo mật kernel-level:"
      info "  curl -fsSL https://gvisor.dev/archive.key | sudo gpg --dearmor -o /usr/share/keyrings/gvisor-archive-keyring.gpg"
      info "  echo 'deb [arch=amd64 signed-by=/usr/share/keyrings/gvisor-archive-keyring.gpg] https://storage.googleapis.com/gvisor/releases release main' | sudo tee /etc/apt/sources.list.d/gvisor.list"
      info "  sudo apt update && sudo apt install runsc"
      info "  sudo runsc install && sudo systemctl reload docker"
      ;;
  esac
fi

# ════════════════════════════════════════════════════════════════════
step "4/5  Index project"
# ════════════════════════════════════════════════════════════════════

info "Project : $PROJECT_DIR"
echo ""
bash "$SCRIPT_DIR/index.sh" "$PROJECT_DIR"
ok "Indexing hoàn thành."
inc_ok

# ════════════════════════════════════════════════════════════════════
step "5/5  Cấu hình editor"
# ════════════════════════════════════════════════════════════════════

MCP_WRAPPER="$SCRIPT_DIR/mcp-server.sh"
if [[ ! -x "$MCP_WRAPPER" ]]; then
  chmod +x "$MCP_WRAPPER"
fi

echo ""
info "Chọn editor cần cấu hình (có thể chọn nhiều):"
info "  [1] Claude Code"
info "  [2] Cursor"
info "  [3] VS Code / GitHub Copilot"
info "  [4] Tất cả"
info "  [0] Bỏ qua"
echo ""
ask "Lựa chọn [0-4]:"
read -r EDITOR_CHOICE

configure_cursor() {
  local CURSOR_CONFIG="$HOME/.cursor/mcp.json"
  local WRAPPER_PATH="$MCP_WRAPPER"

  if ! command -v python3 &>/dev/null; then
    warn "python3 không tìm thấy — bỏ qua tự động cấu hình Cursor."
    info "Cài python3 rồi chạy lại, hoặc sửa thủ công:"
    info "  copy nội dung từ mcp-configs/cursor.mcp.json → ~/.cursor/mcp.json"
    info "  Thay /absolute/path/ bằng: $WRAPPER_PATH"
    inc_warn
    return
  fi

  mkdir -p "$(dirname "$CURSOR_CONFIG")"

  if [[ -f "$CURSOR_CONFIG" ]]; then
    local ERR
    ERR=$(python3 - "$CURSOR_CONFIG" "$WRAPPER_PATH" 2>&1 <<'PYEOF'
import sys, json, re
def strip_jsonc(s):
    """Strip // comments (outside strings) and trailing commas."""
    out, i, n = [], 0, len(s)
    while i < n:
        if s[i] == '"':
            j = i + 1
            while j < n:
                if s[j] == '\\': j += 2; continue
                if s[j] == '"': j += 1; break
                j += 1
            out.append(s[i:j]); i = j
        elif s[i:i+2] == '//':
            while i < n and s[i] != '\n': i += 1
        else:
            out.append(s[i]); i += 1
    return re.sub(r',(\s*[}\]])', r'\1', ''.join(out))
config_path, wrapper = sys.argv[1], sys.argv[2]
with open(config_path) as f:
    cfg = json.loads(strip_jsonc(f.read()))
cfg.setdefault("mcpServers", {})["gitnexus"] = {"type": "stdio", "command": "bash", "args": [wrapper]}
with open(config_path, "w") as f:
    json.dump(cfg, f, indent=2)
PYEOF
    )
    local _rc=$?
    if [[ $_rc -ne 0 ]]; then
      fail "Không thể parse $CURSOR_CONFIG: $ERR"
      info "Hãy sửa file thủ công: copy nội dung từ mcp-configs/cursor.mcp.json"
      inc_fail
      return
    fi
    ok "Đã cập nhật $CURSOR_CONFIG"
  else
    if printf '{\n  "mcpServers": {\n    "gitnexus": {\n      "type": "stdio",\n      "command": "bash",\n      "args": ["%s"]\n    }\n  }\n}\n' \
        "$WRAPPER_PATH" > "$CURSOR_CONFIG"; then
      ok "Đã tạo $CURSOR_CONFIG"
    else
      fail "Không thể ghi file: $CURSOR_CONFIG"
      inc_fail
      return
    fi
  fi
  inc_ok
}

configure_claude_code() {
  if ! command -v claude &>/dev/null; then
    warn "claude CLI không tìm thấy — bỏ qua Claude Code."
    info "Cài Claude Code tại: https://claude.ai/download"
    inc_warn
    return
  fi
  # --scope project: ghi vào .mcp.json tại root của PROJECT_DIR (commit vào version control)
  # cd vào PROJECT_DIR để claude detect đúng project scope
  (cd "$PROJECT_DIR" && claude mcp add --scope project gitnexus -- "$MCP_WRAPPER")
  ok "Đã đăng ký gitnexus MCP với Claude Code."
  inc_ok
}

configure_vscode() {
  local VSCODE_DIR="$PROJECT_DIR/.vscode"
  local VSCODE_CONFIG="$VSCODE_DIR/mcp.json"
  local WRAPPER_PATH="$MCP_WRAPPER"

  if ! command -v python3 &>/dev/null; then
    warn "python3 không tìm thấy — bỏ qua tự động cấu hình VS Code."
    info "Cài python3 rồi chạy lại, hoặc sửa thủ công:"
    info "  copy nội dung từ mcp-configs/vscode.mcp.json → .vscode/mcp.json trong project"
    info "  Thay /absolute/path/ bằng: $WRAPPER_PATH"
    inc_warn
    return
  fi

  if ! mkdir -p "$VSCODE_DIR"; then
    fail "Không thể tạo thư mục: $VSCODE_DIR"
    inc_fail
    return
  fi

  if [[ -f "$VSCODE_CONFIG" ]]; then
    local ERR
    ERR=$(python3 - "$VSCODE_CONFIG" "$WRAPPER_PATH" 2>&1 <<'PYEOF'
import sys, json, re
def strip_jsonc(s):
    """Strip // comments (outside strings) and trailing commas."""
    out, i, n = [], 0, len(s)
    while i < n:
        if s[i] == '"':
            j = i + 1
            while j < n:
                if s[j] == '\\': j += 2; continue
                if s[j] == '"': j += 1; break
                j += 1
            out.append(s[i:j]); i = j
        elif s[i:i+2] == '//':
            while i < n and s[i] != '\n': i += 1
        else:
            out.append(s[i]); i += 1
    return re.sub(r',(\s*[}\]])', r'\1', ''.join(out))
config_path, wrapper = sys.argv[1], sys.argv[2]
with open(config_path) as f:
    cfg = json.loads(strip_jsonc(f.read()))
cfg.setdefault("servers", {})["gitnexus"] = {"type": "stdio", "command": "bash", "args": [wrapper]}
with open(config_path, "w") as f:
    json.dump(cfg, f, indent=2)
PYEOF
    )
    local _rc=$?
    if [[ $_rc -ne 0 ]]; then
      fail "Không thể parse $VSCODE_CONFIG: $ERR"
      info "Hãy sửa file thủ công: copy nội dung từ mcp-configs/vscode.mcp.json"
      inc_fail
      return
    fi
    ok "Đã cập nhật $VSCODE_CONFIG"
  else
    if printf '{\n  "servers": {\n    "gitnexus": {\n      "type": "stdio",\n      "command": "bash",\n      "args": ["%s"]\n    }\n  }\n}\n' \
        "$WRAPPER_PATH" > "$VSCODE_CONFIG"; then
      ok "Đã tạo $VSCODE_CONFIG"
    else
      fail "Không thể ghi file: $VSCODE_CONFIG"
      inc_fail
      return
    fi
  fi
  inc_ok
}

case "${EDITOR_CHOICE:-0}" in
  1) configure_claude_code ;;
  2) configure_cursor ;;
  3) configure_vscode ;;
  4) configure_claude_code; configure_cursor; configure_vscode ;;
  0) warn "Bỏ qua cấu hình editor — tự cấu hình thủ công theo README."; inc_warn ;;
  *) warn "Lựa chọn không hợp lệ — bỏ qua."; inc_warn ;;
esac

# ════════════════════════════════════════════════════════════════════
echo ""
echo -e "${BOLD}================================================================"
echo    "  Kết quả"
echo -e "================================================================${RESET}"
echo -e "  ${GREEN}OK${RESET}   : $PASS"
echo -e "  ${YELLOW}WARN${RESET} : $WARN"
echo -e "  ${RED}FAIL${RESET} : $FAIL"
echo    "================================================================"

if [[ $FAIL -gt 0 ]]; then
  echo -e "\n${RED}Có lỗi cần xử lý trước khi dùng GitNexus MCP.${RESET}"
  exit 1
fi

echo ""
echo -e "${GREEN}${BOLD}Hoàn tất!${RESET} Khởi động lại editor để áp dụng MCP config."
echo ""
echo    "  Index    : ls ~/.gitnexus-secure/"
echo    "  Re-index : $SCRIPT_DIR/index.sh $PROJECT_DIR"
echo    "  Image    : docker image inspect gitnexus-secure:latest --format '{{.Created}}'"
echo    "  Docs     : $REPO_DIR/README.md"
echo ""
