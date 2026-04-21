#!/usr/bin/env bash
# Chạy gitnexus analyze với network hoàn toàn bị chặn.
# Source code được mount read-write (cần thiết để gitnexus tạo .gitnexus/ trong project).
# MCP server sau đó chỉ mount .gitnexus/ với :ro — không cần thấy source code.
# Tương thích: macOS, Linux, Windows Git Bash.
#
# Cách dùng:
#   ./index.sh <project_dir> [gitnexus-args...]
#   ./index.sh /path/to/project --force
#   ./index.sh /path/to/project --force --embeddings
#
# Biến môi trường (tất cả đều có giá trị mặc định):
#   GITNEXUS_VERSION    — tag Docker (mặc định: latest)
#   GITNEXUS_IMAGE      — tên image local (mặc định: gitnexus-secure:<version>)
#   GITNEXUS_DATA_DIR  — thư mục host lưu registry và index (mặc định: ~/.gitnexus-secure)
#   GITNEXUS_MEMORY     — giới hạn RAM (mặc định: 4g)
#   GITNEXUS_PIDS       — giới hạn số process (mặc định: 200)
#   GITNEXUS_EXTRA_ARGS — các flag bổ sung cho gitnexus analyze (gộp với args dòng lệnh)
#   DOCKER_RUNTIME      — override runtime (mặc định: tự phát hiện gVisor/runc)
set -euo pipefail

# ── portable_realpath: tương thích macOS (không có GNU realpath), Linux, Git Bash ───
portable_realpath() {
  if command -v realpath &>/dev/null; then
    realpath "$1"
  else
    # Fallback: cd vào thư mục và lấy đường dẫn tuyệt đối
    # Nếu thư mục không tồn tại, trả về đường dẫn tuyệt đối để directory check bên dưới bắt lỗi
    if [[ -d "$1" ]]; then
      ( cd "$1" && pwd )
    else
      case "$1" in
        /*) echo "$1" ;;
        *)  echo "$PWD/$1" ;;
      esac
    fi
  fi
}

# ── Kiểm tra đối số ─────────────────────────────────────────────────────
if [[ $# -lt 1 ]]; then
  echo "Cách dùng: $(basename "$0") <project_dir> [gitnexus-args...]"
  echo "  Ví dụ:   $(basename "$0") /path/to/your/project --force"
  exit 1
fi

# ── Biến cấu hình ─────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

GITNEXUS_VERSION="${GITNEXUS_VERSION:-latest}"
# GITNEXUS_DATA_DIR: thư mục lưu global registry và dữ liệu của gitnexus
# (bind mount vào container tại /data/gitnexus)
# Mặc định: ~/.gitnexus-secure (khác với ~/.gitnexus của native gitnexus)
GITNEXUS_DATA_DIR="${GITNEXUS_DATA_DIR:-$HOME/.gitnexus-secure}"
GITNEXUS_MEMORY="${GITNEXUS_MEMORY:-4g}"
GITNEXUS_PIDS="${GITNEXUS_PIDS:-200}"
GITNEXUS_EXTRA_ARGS="${GITNEXUS_EXTRA_ARGS:-}"

# Image local được build từ Dockerfile (không dùng ghcr.io — image đó là web UI, không phải CLI)
LOCAL_IMAGE="${GITNEXUS_IMAGE:-gitnexus-secure:${GITNEXUS_VERSION}}"
PROJECT_DIR="$(portable_realpath "$1")"
# Args từ $2 trở đi được truyền thẳng vào gitnexus analyze (gộp với GITNEXUS_EXTRA_ARGS)
CLI_EXTRA_ARGS="${*:2}"

# Nhận diện Windows Git Bash — cần tắt path conversion để Docker nhận đúng đường dẫn
# Git Bash tự động đổi /c/Users/... → C:\Users\... khi gọi lệnh non-bash, làm hỏng -v mount
if [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* ]]; then
  export MSYS_NO_PATHCONV=1
  export MSYS2_ARG_CONV_EXCL='*'
fi

# Phát hiện gVisor runtime (cô lập kernel-level — tốt hơn runc mặc định)
# gVisor chặn syscall nguy hiếm, ngăn container escape khỏi ảnh hưởng kernel host
if [[ -z "${DOCKER_RUNTIME:-}" ]]; then
  if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"runsc"'; then
    DOCKER_RUNTIME="runsc"
  else
    DOCKER_RUNTIME=""
  fi
fi
RUNTIME_LABEL="${DOCKER_RUNTIME:-runc (yếu hơn, giữ nguyên)}"

echo "================================================================"
echo " GitNexus Secure Indexer"
echo " Project : $PROJECT_DIR"
echo " Image   : $LOCAL_IMAGE"
echo " Data    : $GITNEXUS_DATA_DIR"
echo " Runtime : $RUNTIME_LABEL"
echo " Memory  : $GITNEXUS_MEMORY  |  PIDs: $GITNEXUS_PIDS"
echo " Network : NONE (hoàn toàn bị chặn)"
echo "================================================================"

# Kiểm tra thư mục tồn tại
if [[ ! -d "$PROJECT_DIR" ]]; then
  echo "[ERROR] Thư mục không tồn tại: $PROJECT_DIR"
  exit 1
fi

# Kiểm tra Docker đang chạy
if ! docker info &>/dev/null; then
  echo "[ERROR] Docker daemon không chạy."
  exit 1
fi

# Portable .env check — không dùng compgen vì không tương thích Git Bash
if ls "$PROJECT_DIR"/.env* >/dev/null 2>&1; then
  echo ""
  echo "[WARN] Phát hiện file .env trong project."
  echo "       GitNexus CÓ THỂ ĐỌC file .env (mount read-write để tạo .gitnexus/)."
  echo "       Network bị chặn hoàn toàn — không thể gửi dữ liệu ra ngoài."
  echo ""
fi

echo "[*] Tạo thư mục data (nếu chưa có)..."
mkdir -p "$GITNEXUS_DATA_DIR"

# Build image local nếu chưa có (chỉ cần làm 1 lần, hoặc khi đổi version)
# Network được dùng lúc build (npm install) — sau đó runtime chạy --network=none
if ! docker image inspect "$LOCAL_IMAGE" &>/dev/null; then
  echo "[*] Building image $LOCAL_IMAGE từ Dockerfile..."
  docker build \
    --build-arg GITNEXUS_VERSION="$GITNEXUS_VERSION" \
    -t "$LOCAL_IMAGE" \
    "$REPO_DIR"
else
  echo "[*] Dùng image cache: $LOCAL_IMAGE"
fi

echo "[*] Bắt đầu indexing..."

# Tự động thêm --skip-git nếu không có .git ngay trong PROJECT_DIR.
# Lý do: container chỉ mount PROJECT_DIR vào /workspace — nếu .git nằm ở thư mục cha
# (monorepo), gitnexus không thấy .git và báo lỗi "Not a git repository".
# git -C vẫn tìm thấy .git ở parent trên host, nên phải check trực tiếp thư mục.
HAS_GIT=false
[[ -d "$PROJECT_DIR/.git" ]] && HAS_GIT=true

# Gộp args: CLI args ($2+) + GITNEXUS_EXTRA_ARGS từ env; tự động thêm --skip-git nếu cần
ALL_EXTRA_ARGS="${CLI_EXTRA_ARGS}${CLI_EXTRA_ARGS:+ }${GITNEXUS_EXTRA_ARGS}"
if [[ "$HAS_GIT" == "false" ]] && [[ "$ALL_EXTRA_ARGS" != *"--skip-git"* ]]; then
  echo "[INFO] Không có .git trong project dir (monorepo?) — tự động thêm --skip-git"
  ALL_EXTRA_ARGS="--skip-git${ALL_EXTRA_ARGS:+ }${ALL_EXTRA_ARGS}"
fi

# shellcheck disable=SC2086
docker run --rm \
  ${DOCKER_RUNTIME:+--runtime="$DOCKER_RUNTIME"} \
  --network=none \
  --ipc=none \
  --cgroupns=private \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  --pids-limit="$GITNEXUS_PIDS" \
  --memory="$GITNEXUS_MEMORY" \
  --user "$(id -u):$(id -g)" \
  --tmpfs /tmp:rw,noexec,nosuid,size=256m \
  --tmpfs /var/tmp:rw,noexec,nosuid,size=128m \
  -v "${PROJECT_DIR}:/workspace" \
  -v "${GITNEXUS_DATA_DIR}:/data/gitnexus" \
  -e HOME=/data/gitnexus \
  -e GITNEXUS_HOME=/data/gitnexus \
  "$LOCAL_IMAGE" \
  analyze /workspace $ALL_EXTRA_ARGS

# Register .gitnexus/ vào global registry rồi patch host path trong registry.json
# Chiến lược: vẫn mount /workspace (container không thấy host path) →
#   gitnexus index ghi path=/workspace → ta patch registry.json trên host
#   thay /workspace → PROJECT_DIR thực sự.
# Security: container không bao giờ thấy host path thực.
# MCP server sau đó chỉ mount <project>/.gitnexus/ (không cần full source).
echo "[*] Đăng ký project vào registry..."
INDEX_FLAGS=""
[[ "$HAS_GIT" == "false" ]] && INDEX_FLAGS="--allow-non-git"
# shellcheck disable=SC2086
docker run --rm \
  ${DOCKER_RUNTIME:+--runtime="$DOCKER_RUNTIME"} \
  --network=none \
  --ipc=none \
  --cgroupns=private \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  --pids-limit=50 \
  --memory=256m \
  --user "$(id -u):$(id -g)" \
  --tmpfs /tmp:rw,noexec,nosuid,size=64m \
  -v "${PROJECT_DIR}:/workspace" \
  -v "${GITNEXUS_DATA_DIR}:/data/gitnexus" \
  -e HOME=/data/gitnexus \
  -e GITNEXUS_HOME=/data/gitnexus \
  "$LOCAL_IMAGE" \
  index $INDEX_FLAGS /workspace

# Patch registry.json: thay /workspace → PROJECT_DIR (host path thực)
# gitnexus mcp sẽ đọc storagePath từ registry để biết đường dẫn .gitnexus/
echo "[*] Cập nhật registry với host path..."
if ! command -v python3 &>/dev/null; then
  echo "[ERROR] python3 không tìm thấy — bắt buộc để patch registry."
  echo "        Windows : https://www.python.org/downloads/ (thêm vào PATH)"
  echo "        macOS   : brew install python3  (hoặc xcode-select --install)"
  echo "        Linux   : sudo apt install python3"
  exit 1
fi
python3 - "${GITNEXUS_DATA_DIR}/registry.json" "/workspace" "${PROJECT_DIR}" <<'PYEOF'
import sys, json
reg_path, container_path, host_path = sys.argv[1], sys.argv[2], sys.argv[3]
with open(reg_path) as f:
    data = json.load(f)
for entry in data:
    if entry.get("path") == container_path:
        entry["path"] = host_path
    if entry.get("storagePath", "").startswith(container_path + "/") or \
       entry.get("storagePath") == container_path:
        entry["storagePath"] = host_path + entry["storagePath"][len(container_path):]
with open(reg_path, "w") as f:
    json.dump(data, f, indent=2)
print(f"  patched: {container_path} → {host_path}")
PYEOF

echo ""
echo "[OK] Indexing hoàn thành. Index đã lưu vào: $GITNEXUS_DATA_DIR"
echo "================================================================"
