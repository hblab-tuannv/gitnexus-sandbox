#!/usr/bin/env bash
# Cấu hình MCP cho Claude Code (chạy một lần trong terminal).
# Dùng mcp-server.sh wrapper để đảm bảo --user, gVisor, và toàn bộ security flags.
#
# Cách dùng:
#   SCRIPT_DIR=/absolute/path/to/GitNexus-Security bash claude-code-setup.sh
set -euo pipefail

SCRIPT_DIR="${SCRIPT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
MCP_WRAPPER="${SCRIPT_DIR}/scripts/mcp-server.sh"

if [[ ! -x "$MCP_WRAPPER" ]]; then
  echo "[ERROR] Không tìm thấy hoặc chưa có quyền thực thi: $MCP_WRAPPER"
  echo "        Chạy: chmod +x ${SCRIPT_DIR}/scripts/mcp-server.sh"
  exit 1
fi

echo "[*] Đăng ký gitnexus MCP với Claude Code..."
echo "    Wrapper : $MCP_WRAPPER"

# macOS / Linux
claude mcp add --scope project gitnexus -- "$MCP_WRAPPER"

echo "[OK] Hoàn thành. Khởi động lại Claude Code để áp dụng."
