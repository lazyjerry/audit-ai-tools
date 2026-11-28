#!/usr/bin/env bash
# scan-local.sh — 本機掃描輔助腳本
# 供 Claude 參照執行，變數由呼叫端設定：SCAN_ROOT

set -euo pipefail

SCAN_ROOT="${SCAN_ROOT:-$PWD}"

# ── L0：偵測 ~/.ai-global/ 與 symlink ──────────────────────────────────────

AI_GLOBAL_EXISTS=false
[ -d "$HOME/.ai-global" ] && AI_GLOBAL_EXISTS=true
AI_GLOBAL_REAL=$(realpath "$HOME/.ai-global" 2>/dev/null || true)

# 對每個工具子目錄，判斷是否為指向 ~/.ai-global/ 的 symlink
# 若是，僅掃描 ~/.ai-global/ 一次，跳過重複路徑
check_symlink() {
  local TARGET="$1"
  if [ -L "$TARGET" ]; then
    local LINK_DEST
    LINK_DEST=$(realpath "$TARGET" 2>/dev/null || true)
    if [ "$AI_GLOBAL_EXISTS" = true ] && [[ "$LINK_DEST" == "$AI_GLOBAL_REAL"* ]]; then
      # 寫到 stderr：stdout 是給 read_files 的檔案清單
      # ${LINK_DEST} 要加大括號：bash 3.2 會把緊接在後的全形字吃進變數名稱
      echo "SKIP_SYMLINK: ${TARGET} -> ${LINK_DEST}（已由 ~/.ai-global/ 涵蓋）" >&2
      return 0  # 跳過
    fi
  fi
  return 1  # 不跳過
}

# ── L1：列舉所有安裝項目 ──────────────────────────────────────────────────

# 列舉一個分類目錄。用法：list_dir <目錄> <find 條件...>
# - 目錄本身是指向 ~/.ai-global/ 的 symlink 時跳過（L0）
# - find -L：目錄底下的項目常是 symlink（例如 ai-global 投影的 skill），不跟隨就讀不到
# - || true：目錄不存在或 find 沒找到東西會回非零，在 set -e 與 pipefail 下會讓整支腳本靜默中止
list_dir() {
  local DIR="$1"
  shift
  if check_symlink "$DIR"; then
    return 0
  fi
  find -L "$DIR" "$@" 2>/dev/null || true
}

list_items() {
  local ROOT="$1"

  # agents_md（AGENTS.md / CLAUDE.md / GEMINI.md）
  find "$ROOT" -maxdepth 3 \( -name "AGENTS.md" -o -name "CLAUDE.md" -o -name "GEMINI.md" \) \
    2>/dev/null | grep -v "/.git/" || true

  # skills
  list_dir "$ROOT/skills" -name "SKILL.md"
  list_dir "$ROOT/skill"  -name "SKILL.md"   # opencode

  # agents
  list_dir "$ROOT/agents"    -maxdepth 2 -name "*.md"
  list_dir "$ROOT/droids"    -maxdepth 2 -name "*.md"   # factory
  list_dir "$ROOT/subagents" -maxdepth 2 -name "*.md"   # clawdbot

  # commands
  list_dir "$ROOT/commands" -name "*.md"
  list_dir "$ROOT/command"  -name "*.md"   # opencode

  # rules
  list_dir "$ROOT/rules"    \( -name "*.md" -o -name "*.txt" -o -name "*.cursorrules" \)
  list_dir "$ROOT/steering" -name "*.md"   # kiro

  # plugins（Claude 特有）
  # 只輸出路徑，內容交給 read_files；不能在這裡 cat，否則 JSON 的每一行都會被當成檔名
  if [ -f "$ROOT/plugins/installed_plugins.json" ]; then
    echo "$ROOT/plugins/installed_plugins.json"
  fi
  list_dir "$ROOT/plugins/cache" -type f \
    \( -name "*.md" -o -name "*.json" -o -name "*.js" -o -name "*.ts" -o -name "*.sh" \)
}

# ── L2：讀取所有檔案內容（超過 50KB 略過）───────────────────────────────────

read_files() {
  while IFS= read -r FILE; do
    local SIZE
    SIZE=$(wc -c < "$FILE" 2>/dev/null || echo 0)
    if [ "$SIZE" -gt 51200 ]; then
      echo "[SKIP: 超過 50KB] $FILE"
    else
      echo "=== $FILE ==="
      cat "$FILE"
    fi
  done
}

# ── 主流程 ───────────────────────────────────────────────────────────────────

echo "=== 掃描根目錄：$SCAN_ROOT ==="
list_items "$SCAN_ROOT" | sort -u | read_files
