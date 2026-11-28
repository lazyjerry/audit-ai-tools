#!/usr/bin/env bash
# tests/run.sh — scan-local.sh / scan-github.sh 的黑箱測試
# 用法：bash tests/run.sh
# 每個測試在暫存目錄建 fixture（假的 HOME、~/.ai-global、工具目錄），執行腳本後比對輸出。

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0

assert_contains() {
  local NAME="$1" HAYSTACK="$2" NEEDLE="$3"
  if printf '%s' "$HAYSTACK" | grep -qF -- "$NEEDLE"; then
    PASS=$((PASS + 1)); printf 'ok   %s\n' "$NAME"
  else
    FAIL=$((FAIL + 1)); printf 'FAIL %s\n     預期輸出包含：%s\n' "$NAME" "$NEEDLE"
  fi
}

assert_not_contains() {
  local NAME="$1" HAYSTACK="$2" NEEDLE="$3"
  if printf '%s' "$HAYSTACK" | grep -qF -- "$NEEDLE"; then
    FAIL=$((FAIL + 1)); printf 'FAIL %s\n     預期輸出不含：%s\n' "$NAME" "$NEEDLE"
  else
    PASS=$((PASS + 1)); printf 'ok   %s\n' "$NAME"
  fi
}

# 建立仿 ai-global 佈局的假 HOME：
#   $HOME/.ai-global/v-skills/acme/pack/demo/SKILL.md   （實體檔）
#   $HOME/.ai-global/skills/demo -> ../v-skills/acme/pack/demo（相對 symlink）
#   $HOME/.claude/skills -> $HOME/.ai-global/skills（整個分類目錄 symlink）
make_home() {
  local H
  H="$(mktemp -d)"
  mkdir -p "$H/.ai-global/v-skills/acme/pack/demo" "$H/.ai-global/skills" "$H/.claude"
  printf 'SYMLINKED_SKILL_BODY\n' > "$H/.ai-global/v-skills/acme/pack/demo/SKILL.md"
  ln -s ../v-skills/acme/pack/demo "$H/.ai-global/skills/demo"
  ln -s "$H/.ai-global/skills" "$H/.claude/skills"
  printf '%s' "$H"
}

# ── scan-local.sh ──────────────────────────────────────────────────────────

test_local_reads_symlinked_skill() {
  local H OUT
  H="$(make_home)"
  OUT="$(HOME="$H" SCAN_ROOT="$H/.ai-global" bash "$REPO_ROOT/scan-local.sh" 2>&1)"
  assert_contains "scan-local 讀得到 symlink 進來的 skill" "$OUT" "SYMLINKED_SKILL_BODY"
  rm -rf "$H"
}

test_local_survives_missing_categories() {
  # 掃描根目錄沒有 AGENTS.md、也缺大部分分類目錄時，仍要讀到存在的 skill
  local H OUT RC
  H="$(mktemp -d)"
  mkdir -p "$H/root/skills/plain"
  printf 'PLAIN_SKILL_BODY\n' > "$H/root/skills/plain/SKILL.md"
  OUT="$(HOME="$H" SCAN_ROOT="$H/root" bash "$REPO_ROOT/scan-local.sh" 2>&1)"; RC=$?
  assert_contains "scan-local 缺 AGENTS.md 與部分分類目錄時仍讀到 skill" "$OUT" "PLAIN_SKILL_BODY"
  assert_contains "scan-local 缺分類目錄時離開碼為 0" "rc=$RC" "rc=0"
  rm -rf "$H"
}

test_local_skips_category_symlinked_to_ai_global() {
  # ~/.claude/skills -> ~/.ai-global/skills：掃 ~/.claude 時跳過，交給 ~/.ai-global 那一輪
  local H OUT
  H="$(make_home)"
  OUT="$(HOME="$H" SCAN_ROOT="$H/.claude" bash "$REPO_ROOT/scan-local.sh" 2>&1)"
  assert_contains     "scan-local 回報跳過指向 ~/.ai-global 的分類目錄" "$OUT" "SKIP_SYMLINK"
  assert_not_contains "scan-local 不重複讀取 ~/.ai-global 已涵蓋的 skill" "$OUT" "SYMLINKED_SKILL_BODY"
  rm -rf "$H"
}

test_local_survives_missing_categories
test_local_reads_symlinked_skill
test_local_reads_installed_plugins_json() {
  # installed_plugins.json 要當成一個檔案讀，不能把它的內容當成檔案清單
  local H OUT RC
  H="$(mktemp -d)"
  mkdir -p "$H/root/plugins"
  printf '{\n  "plugins": "PLUGINS_JSON_BODY"\n}\n' > "$H/root/plugins/installed_plugins.json"
  OUT="$(HOME="$H" SCAN_ROOT="$H/root" bash "$REPO_ROOT/scan-local.sh" 2>&1)"; RC=$?
  assert_contains "scan-local 以檔案為單位讀 installed_plugins.json" "$OUT" "=== $H/root/plugins/installed_plugins.json ==="
  assert_contains "scan-local 讀到 installed_plugins.json 的內容" "$OUT" "PLUGINS_JSON_BODY"
  assert_contains "scan-local 讀 installed_plugins.json 時離開碼為 0" "rc=$RC" "rc=0"
  rm -rf "$H"
}

test_local_skips_category_symlinked_to_ai_global
test_local_reads_installed_plugins_json

# ── scan-github.sh ─────────────────────────────────────────────────────────

# 建立本機 fixture 倉庫，回傳暫存根目錄（倉庫在 $T/src，假的 gh 在 $T/bin）
make_repo() {
  local T
  T="$(mktemp -d)"
  mkdir -p "$T/src/bin" "$T/bin"
  printf '# demo\n' > "$T/src/README.md"
  printf 'install:\n\techo MAKEFILE_BODY\n' > "$T/src/Makefile"
  printf '#!/bin/sh\necho INSTALL_NOEXT_BODY\n' > "$T/src/install"
  printf '#!/usr/bin/env bash\necho BIN_TOOL_BODY\n' > "$T/src/bin/tool"
  printf 'NOT_A_SCRIPT_BODY\n' > "$T/src/LICENSE"
  (
    cd "$T/src" && git init -q && git add -A &&
      git -c user.name=test -c user.email=fixture commit -q -m init
  ) >/dev/null 2>&1
  # 假的 gh：測試不連外
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/gh"
  chmod +x "$T/bin/gh"
  printf '%s' "$T"
}

run_github_scan() {
  local T="$1"
  PATH="$T/bin:$PATH" OWNER=fixture REPO=fixture CLONE_URL="file://$T/src" \
    bash "$REPO_ROOT/scan-github.sh" 2>&1
}

test_github_reads_makefile() {
  local T OUT
  T="$(make_repo)"
  OUT="$(run_github_scan "$T")"
  assert_contains "scan-github 讀得到 Makefile" "$OUT" "MAKEFILE_BODY"
  rm -rf "$T"
}

test_github_reads_extensionless_scripts() {
  # 沒有副檔名的腳本（install、bin/ 下的工具）以開頭的 #! 辨識
  local T OUT
  T="$(make_repo)"
  OUT="$(run_github_scan "$T")"
  assert_contains     "scan-github 讀得到無副檔名的 install 腳本" "$OUT" "INSTALL_NOEXT_BODY"
  assert_contains     "scan-github 讀得到子目錄裡無副檔名的腳本" "$OUT" "BIN_TOOL_BODY"
  assert_not_contains "scan-github 不讀沒有 #! 的無副檔名檔案" "$OUT" "NOT_A_SCRIPT_BODY"
  rm -rf "$T"
}

test_github_reads_makefile
test_github_reports_clone_failure() {
  local T OUT RC
  T="$(make_repo)"
  OUT="$(PATH="$T/bin:$PATH" OWNER=fixture REPO=fixture CLONE_URL="file://$T/does-not-exist" \
    bash "$REPO_ROOT/scan-github.sh" 2>&1)"; RC=$?
  assert_contains "scan-github clone 失敗時印出錯誤訊息" "$OUT" "ERROR: 無法 clone file://$T/does-not-exist"
  assert_contains "scan-github clone 失敗時離開碼為 1" "rc=$RC" "rc=1"
  rm -rf "$T"
}

test_github_reads_extensionless_scripts
test_github_reports_clone_failure

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
