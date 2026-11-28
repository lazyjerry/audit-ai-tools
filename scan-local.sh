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
      # 寫到 stderr：stdout 是給 scan-report.sh 的檔案清單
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

# 列舉 skills 目錄：SKILL.md 之外，skill 附帶的腳本與參考文件也要掃。
# 沒有副檔名的檔案以開頭的 #! 辨識是不是腳本；圖片等其他副檔名不列
list_skill_files() {
  list_dir "$1" -type f ! -path "*/node_modules/*" ! -path "*/.git/*" |
  while IFS= read -r FILE; do
    case "${FILE##*/}" in
      *.md | *.json | *.js | *.mjs | *.cjs | *.ts | *.sh | *.py | *.yaml | *.yml | *.toml | \
        Makefile | makefile | GNUmakefile | Dockerfile)
        echo "$FILE"
        ;;
      *.*) ;;
      *)
        if [ "$(head -c 2 "$FILE" 2>/dev/null)" = "#!" ]; then
          echo "$FILE"
        fi
        ;;
    esac
  done
}

list_items() {
  local ROOT="$1"

  # agents_md（AGENTS.md / CLAUDE.md / GEMINI.md）
  find "$ROOT" -maxdepth 3 \( -name "AGENTS.md" -o -name "CLAUDE.md" -o -name "GEMINI.md" \) \
    2>/dev/null | grep -v "/.git/" || true

  # skills
  list_skill_files "$ROOT/skills"
  list_skill_files "$ROOT/skill"   # opencode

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
  # 只輸出路徑，內容交給 scan-report.sh；不能在這裡 cat，否則 JSON 的每一行都會被當成檔名
  if [ -f "$ROOT/plugins/installed_plugins.json" ]; then
    echo "$ROOT/plugins/installed_plugins.json"
  fi
  list_dir "$ROOT/plugins/cache" -type f \
    \( -name "*.md" -o -name "*.json" -o -name "*.js" -o -name "*.ts" -o -name "*.sh" \)
}

# ── L2：輸出檔案清單、規則命中與內容（由 scan-report.sh 處理）──────────────

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# ── 主流程 ───────────────────────────────────────────────────────────────────

echo "=== 掃描根目錄：$SCAN_ROOT ==="
list_items "$SCAN_ROOT" | sort -u | bash "$SCRIPT_DIR/scan-report.sh"
