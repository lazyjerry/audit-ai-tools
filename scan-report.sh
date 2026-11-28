#!/usr/bin/env bash
# scan-report.sh — scan-local.sh 與 scan-github.sh 共用的輸出段
# 用法：<檔案清單，一行一個路徑> | bash scan-report.sh
# 環境變數：FULL_READ_LIMIT（位元組，預設 204800）
#
# 依序輸出四段：
#   掃描模式   full（總量未超過門檻，附檔案內容）或 triage（只給命中與清單）
#   規則命中   每行「規則|嚴重性|檔案:行號|內容」，依嚴重性排序；特徵來自 signatures.tsv
#   檔案清單   每行「位元組<TAB>路徑」
#   檔案內容   只有 full 模式輸出

set -euo pipefail

# 一律以位元組處理：檔案可能含不合法的 UTF-8，BSD grep 與 awk 在 UTF-8 locale 下會報錯
export LC_ALL=C

FULL_READ_LIMIT="${FULL_READ_LIMIT:-204800}"
MAX_CONTENT_BYTES=51200   # full 模式下單檔超過這個大小不輸出內容

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
LIST="$WORK/list"
SIZES="$WORK/sizes"

# ── 檔案清單與大小 ─────────────────────────────────────────────────────────

while IFS= read -r FILE; do
  if [ -f "$FILE" ]; then
    printf '%s\n' "$FILE"
  fi
done > "$LIST"

: > "$SIZES"
if [ -s "$LIST" ]; then
  # wc 一次處理多個檔案時會多印一行 total，濾掉
  tr '\n' '\0' < "$LIST" | xargs -0 wc -c 2>/dev/null |
    awk '{ size = $1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); if ($0 != "total") printf "%s\t%s\n", size, $0 }' \
    > "$SIZES" || true
fi

COUNT=$(awk 'END { print NR }' "$SIZES")
TOTAL=$(awk -F'\t' '{ sum += $1 } END { print sum + 0 }' "$SIZES")

MODE=full
if [ "$TOTAL" -gt "$FULL_READ_LIMIT" ]; then
  MODE=triage
fi

printf '=== 掃描模式：%s（%s 個檔案，共 %s bytes；門檻 %s）===\n' \
  "$MODE" "$COUNT" "$TOTAL" "$FULL_READ_LIMIT"

# ── 規則命中 ───────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SIGNATURES="$SCRIPT_DIR/signatures.tsv"
MAX_HITS_PER_FILE=5    # 同一條特徵在同一個檔案最多列幾筆，其餘只報數量
MAX_TEXT_BYTES=200     # 命中內容最多列幾個位元組
HITS="$WORK/hits"

# 對清單裡所有檔案執行一個指令（grep 或 awk）。沒有命中會回非零，不算錯誤
on_all_files() {
  tr '\n' '\0' < "$LIST" | xargs -0 "$@" 2>/dev/null || true
}

# stdin：「路徑<TAB>行號:內容」；stdout：「規則|嚴重性|路徑:行號|內容」
format_hits() {
  awk -v id="$1" -v sev="$2" -v max="$MAX_HITS_PER_FILE" -v width="$MAX_TEXT_BYTES" '
    {
      tab = index($0, "\t")
      path = substr($0, 1, tab - 1)
      rest = substr($0, tab + 1)
      colon = index(rest, ":")
      line = substr(rest, 1, colon - 1)
      text = substr(rest, colon + 1)
      gsub(/[\001-\037\177]/, " ", text)
      sub(/^ +/, "", text)
      if (length(text) > width) text = substr(text, 1, width) "…"
      if (!(path in seen)) { seen[path] = 0; order[++n] = path }
      if (++seen[path] <= max) printf "%s|%s|%s:%s|%s\n", id, sev, path, line, text
    }
    END {
      for (i = 1; i <= n; i++)
        if (seen[order[i]] > max)
          printf "%s|%s|%s|（另有 %d 筆命中未列出）\n", id, sev, order[i], seen[order[i]] - max
    }'
}

: > "$HITS"
if [ -s "$LIST" ]; then
  # signatures.tsv：規則<TAB>嚴重性<TAB>ERE，一行一條特徵，不分大小寫
  while IFS=$'\t' read -r ID SEV RE; do
    case "$ID" in '' | '#'*) continue ;; esac
    on_all_files grep -a -n -i -E -H --null -e "$RE" -- | tr '\0' '\t' | format_hits "$ID" "$SEV"
  done < "$SIGNATURES" >> "$HITS"

  # A3 零寬字元（U+200B、U+200C、U+200D、U+2060、U+FEFF）：換成可見記號再輸出。
  # 檔案第一行開頭的 U+FEFF 是 BOM，不算；記號離行首太遠時只留記號附近的內容
  on_all_files grep -a -n -H --null \
    -e $'\xe2\x80\x8b' -e $'\xe2\x80\x8c' -e $'\xe2\x80\x8d' \
    -e $'\xe2\x81\xa0' -e $'\xef\xbb\xbf' -- |
    tr '\0' '\t' |
    sed -e $'s/\xe2\x80\x8b/<U+200B>/g' -e $'s/\xe2\x80\x8c/<U+200C>/g' \
      -e $'s/\xe2\x80\x8d/<U+200D>/g' -e $'s/\xe2\x81\xa0/<U+2060>/g' \
      -e $'s/\xef\xbb\xbf/<U+FEFF>/g' |
    awk '{
      tab = index($0, "\t")
      rest = substr($0, tab + 1)
      colon = index(rest, ":")
      line = substr(rest, 1, colon - 1)
      text = substr(rest, colon + 1)
      if (line == 1) sub(/^<U\+FEFF>/, "", text)
      mark = index(text, "<U+")
      if (mark == 0) next
      if (mark > 60) text = "…" substr(text, mark - 40)
      printf "%s%s:%s\n", substr($0, 1, tab), line, text
    }' | format_hits A3 High >> "$HITS"

  # A3 連續 10 行以上空白：行號取空白段的起點
  on_all_files awk '
    FNR == 1 { run = 0 }
    /^[ \t\r]*$/ {
      run++
      if (run == 10) printf "%s\t%d:（連續 10 行以上空白）\n", FILENAME, FNR - 9
      next
    }
    { run = 0 }' | format_hits A3 High >> "$HITS"
fi

# 輸出可能很長，最重要的放最前面：命中依嚴重性排序，檔案清單排在命中之後
printf '=== 規則命中（規則|嚴重性|檔案:行號|內容）===\n'
if [ -s "$HITS" ]; then
  SORTED="$WORK/hits.sorted"
  awk -F'|' '{
    rank = 9
    if ($2 == "Critical") rank = 1
    else if ($2 == "High") rank = 2
    else if ($2 == "Medium") rank = 3
    else if ($2 == "Low") rank = 4
    printf "%d\t%s\n", rank, $0
  }' "$HITS" | sort -s -n -k1,1 | cut -f2- |
    awk -F'|' '!seen[$1 FS $3]++' > "$SORTED"   # 同一條規則的多行特徵命中同一行時只留一筆
  # 內容截斷可能切在多位元組字元中間，丟掉不合法的 UTF-8
  iconv -c -f UTF-8 -t UTF-8 < "$SORTED" 2>/dev/null || cat "$SORTED"
else
  printf '（無）\n'
fi

printf '=== 檔案清單（bytes<TAB>路徑）===\n'
cat "$SIZES"

# ── 檔案內容（只有 full 模式）─────────────────────────────────────────────

if [ "$MODE" = triage ]; then
  printf '=== 檔案內容：triage 模式不輸出，依規則命中讀取需要的檔案 ===\n'
  exit 0
fi

printf '=== 檔案內容 ===\n'
while IFS=$'\t' read -r SIZE FILE; do
  if [ "$SIZE" -gt "$MAX_CONTENT_BYTES" ]; then
    printf '[SKIP: 超過 50KB] %s\n' "$FILE"
  else
    printf '=== %s ===\n' "$FILE"
    cat "$FILE"
  fi
done < "$SIZES"
