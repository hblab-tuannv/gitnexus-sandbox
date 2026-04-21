#!/usr/bin/env bash
# Wrapper chạy MCP server GitNexus với đầy đủ security flags.
# Được gọi bởi editor (Cursor, VS Code) thay vì gọi docker trực tiếp —
# vì JSON config không thể evaluate $(id -u) hay detect gVisor runtime.
#
# Biến môi trường:
#   GITNEXUS_VERSION    — tag Docker (mặc định: latest)
#   GITNEXUS_DATA_DIR   — thư mục host chứa registry và index (mặc định: ~/.gitnexus-secure)
#   GITNEXUS_MEMORY     — giới hạn RAM (mặc định: 1g)
#   DOCKER_RUNTIME      — override runtime (mặc định: tự phát hiện gVisor)
set -euo pipefail

GITNEXUS_VERSION="${GITNEXUS_VERSION:-latest}"
GITNEXUS_DATA_DIR="${GITNEXUS_DATA_DIR:-$HOME/.gitnexus-secure}"
GITNEXUS_MEMORY="${GITNEXUS_MEMORY:-1g}"

# Image local (build từ Dockerfile — không dùng ghcr.io web UI image)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LOCAL_IMAGE="${GITNEXUS_IMAGE:-gitnexus-secure:${GITNEXUS_VERSION}}"

# Build nếu chưa có
if ! docker image inspect "$LOCAL_IMAGE" &>/dev/null; then
  docker build \
    --build-arg GITNEXUS_VERSION="$GITNEXUS_VERSION" \
    -t "$LOCAL_IMAGE" \
    "$REPO_DIR" >&2
fi

# Phát hiện gVisor
if [[ -z "${DOCKER_RUNTIME:-}" ]]; then
  if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"runsc"'; then
    DOCKER_RUNTIME="runsc"
  else
    DOCKER_RUNTIME=""
  fi
fi

# Đọc registry để mount các .gitnexus/ index dirs (không mount full source)
# Container chỉ cần đọc index files — không cần thấy source code
# Security: giảm attack surface so với mount toàn bộ project dir
MOUNT_ARGS=()
if [[ -f "${GITNEXUS_DATA_DIR}/registry.json" ]]; then
  while IFS= read -r storage_path; do
    [[ -z "$storage_path" ]] && continue
    # Validate: phải là absolute path, không được traverse ra ngoài, phải là thư mục thực
    # Chống: registry bị tamper để mount /etc, /, hay path injection
    [[ "$storage_path" != /* ]] && continue          # phải absolute
    [[ "$storage_path" == *..* ]] && continue        # không cho .. traversal
    [[ ! -d "$storage_path" ]] && continue           # phải tồn tại
    # Chỉ mount nếu là .gitnexus dir (tên thư mục phải kết thúc bằng /.gitnexus)
    [[ "$storage_path" != */.gitnexus ]] && continue
    MOUNT_ARGS+=(-v "${storage_path}:${storage_path}:ro")
  done < <(python3 -c "
import json, sys
try:
    data = json.load(open('${GITNEXUS_DATA_DIR}/registry.json'))
    for r in data: print(r.get('storagePath',''))
except: pass
" 2>/dev/null)
fi

# shellcheck disable=SC2086
exec docker run --rm -i \
  ${DOCKER_RUNTIME:+--runtime="$DOCKER_RUNTIME"} \
  --network=none \
  --ipc=none \
  --cgroupns=private \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  --pids-limit=100 \
  --memory="$GITNEXUS_MEMORY" \
  --user "$(id -u):$(id -g)" \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid,size=64m \
  --tmpfs /var/tmp:rw,noexec,nosuid,size=64m \
  -v "${GITNEXUS_DATA_DIR}:/data/gitnexus" \
  "${MOUNT_ARGS[@]}" \
  -e HOME=/data/gitnexus \
  -e GITNEXUS_HOME=/data/gitnexus \
  "$LOCAL_IMAGE" \
  mcp
