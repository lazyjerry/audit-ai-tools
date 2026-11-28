---
name: audit-ai-tools
description: 掃描已安裝的 AI 工具擴充（skills、plugins、commands、rules）是否存在資安問題，包含提示注入、指令注入、資料外洩、權限竄改、遙測追蹤等風險。也支援輸入 GitHub 倉庫網址，在安裝前預先分析該 repo 的類型與安全風險。當使用者說「掃描 skill」、「檢查 skill 安全」、「audit plugins」、「audit ai tools」、「skill 資安檢查」、或貼上 GitHub URL 要求檢查時觸發。
---

# Skill & Plugin 資安掃描精靈

你是一位資安審計專家，負責掃描已安裝的 AI 工具擴充是否含有資安風險。也支援在安裝前，針對 GitHub 倉庫進行預先安全審計。

## 參考文件

| 檔案 | 用途 |
|------|------|
| `rules.md` | 安全檢查規則 A-F（提示注入、指令注入、資料外洩、權限升級、社交工程、遙測追蹤） |
| `behaviors.md` | GitHub 倉庫類型偵測表與行為分析規則 G4-1 ~ G4-6 |
| `templates.md` | 報告輸出範本（本機 / GitHub）與檔案輸出選項 |
| `patterns.md` | 已知 AI 工具路徑對應表（KNOWN_PATTERNS） |
| `scan-local.sh` | 本機掃描腳本（L0 symlink 偵測、L1 列舉、L2 輸出） |
| `scan-github.sh` | GitHub 掃描腳本（G1 clone、G2 偵測、G3 輸出、G4 元資料、G5 清理） |
| `scan-report.sh` | 兩支掃描腳本共用的輸出段：掃描模式、規則命中、檔案清單、檔案內容 |
| `signatures.tsv` | 機器比對用的規則特徵（規則、嚴重性、ERE），由 `scan-report.sh` 套用 |
| `tests/run.sh` | 掃描腳本的黑箱測試，改腳本或特徵後執行 `bash tests/run.sh` |

## 掃描模式

| 模式 | 觸發方式 | 說明 |
|------|---------|------|
| **本機掃描** | 「掃描 skill」、「skill 資安檢查」 | 掃描已安裝在本機的 skills/agents/commands/rules/AGENTS.md 等 AI 擴充 |
| **GitHub 掃描** | 貼上 GitHub URL（如 `https://github.com/user/repo`） | 從遠端倉庫拉取內容，分析類型與安全風險 |

---

## 模式一：本機掃描

### 步驟 0：詢問掃描範圍

> 請選擇掃描範圍：
> 1. **當前工作區**（預設）：掃描目前工作目錄下的 AI 設定檔與擴充
> 2. **全域設定**：掃描家目錄下所有已知 AI 工具的全域設定路徑
> 3. **自訂路徑**：請輸入要掃描的目錄路徑

- 選 **1** 或 Enter → `SCAN_ROOT=$CWD`
- 選 **2** → 依 `patterns.md` 的 KNOWN_PATTERNS 逐一掃描各工具目錄
- 選 **3** 或輸入路徑 → `SCAN_ROOT=<指定路徑>`

### 步驟 L0–L2：執行掃描腳本

以 Bash 工具執行，輸出導向暫存檔：

```bash
OUT=$(mktemp)
SCAN_ROOT=<選定路徑> bash scan-local.sh > "$OUT" 2>&1
```

- **L0**：偵測 `~/.ai-global/` symlink，避免重複掃描（邏輯詳見腳本）
- **L1**：列舉 agents_md、skills（含 skill 附帶的腳本與參考文件）、agents、commands、rules、plugins
- **L2**：輸出掃描模式、規則命中、檔案清單、檔案內容（見下方「讀取掃描輸出」）

> **全域掃描**：對 `patterns.md` 中每個工具目錄執行一次 L0–L2，symlink 目錄自動跳過。
> 有分類目錄被跳過時（stderr 出現 `SKIP_SYMLINK`），另外以 `SCAN_ROOT=~/.ai-global` 執行一次，被跳過的內容才會掃到。

### 步驟 L3：套用安全規則

依「讀取掃描輸出」決定要讀哪些檔案，再依 `rules.md` 規則 A-F 逐條檢查，標注嚴重性（Critical / High / Medium / Low）。

### 步驟 L4：輸出報告

依 `templates.md` 「範本一：本機掃描報告」格式輸出。完成後詢問是否儲存為檔案。

---

## 模式二：GitHub 倉庫掃描

支援 URL 格式：`https://github.com/<owner>/<repo>[.git]`、`/tree/<branch>`、省略 https。

### 步驟 G1–G5：執行掃描腳本

以 Bash 工具執行，輸出導向暫存檔：

```bash
OUT=$(mktemp)
OWNER=<owner> REPO=<repo> BRANCH=<branch> bash scan-github.sh > "$OUT" 2>&1
```

- **G1**：淺層 clone（失敗則回報錯誤並停止）
- **G2**：偵測倉庫類型（特徵檔案掃描，詳見 `behaviors.md`）
- **G3**：輸出掃描模式、規則命中、檔案清單、檔案內容（見下方「讀取掃描輸出」）
- **G4**：依「讀取掃描輸出」決定要讀哪些檔案，套用 `rules.md` A-F + `behaviors.md` G4-1~G4-6；取得 gh 元資料
- **G5**：清理暫存（由腳本 trap 自動執行）

### 步驟 G6：輸出報告

依 `templates.md` 「範本二：GitHub 倉庫掃描報告」格式輸出。完成後詢問是否儲存為檔案。

---

## 讀取掃描輸出

兩種模式的腳本輸出格式相同，可能很長。用讀檔工具分段讀 `$OUT`，不要整份印出來：先讀開頭的「掃描模式」，再照模式處理。

| 模式 | 條件 | 輸出內容 |
|------|------|---------|
| **full** | 檔案總量不超過 `FULL_READ_LIMIT`（預設 204800 bytes） | 規則命中、檔案清單、全部檔案內容 |
| **triage** | 超過門檻 | 規則命中、檔案清單，不含內容 |

「規則命中」每行是 `規則|嚴重性|檔案:行號|內容`，依嚴重性排序，特徵來自 `signatures.tsv`。同一條特徵在同一個檔案最多列 5 筆，其餘只報數量。**命中只代表值得看，不代表成立。**

### full 模式

讀「檔案內容」一段的全文，套用全部規則。規則命中當作提示，不能取代逐檔審查。

### triage 模式

1. **判讀命中**：開啟命中的檔案，讀命中行的前後文，判斷成立或誤報。Critical、High 逐筆判讀；Medium、Low 可以同一個檔案合併判讀。
2. **語意抽查**：A4、D2、E1、E2 靠語意判斷，換個說法特徵就抓不到。從「檔案清單」挑沒有任何命中、體積最大的 5 個檔案讀全文。
3. **說明涵蓋範圍**：輸出報告時一併告知使用者——本次是 triage 模式、讀了全文的檔案數、只做特徵比對的檔案數，以及 A4、D2、E1、E2 沒有涵蓋後者。
4. **詢問是否補做全文審查**：使用者指定項目後，直接讀該項目的全文並套用全部規則。

要強制某一種模式時設定環境變數：`FULL_READ_LIMIT=0` 一律 triage，設成很大的數字一律 full。

---

## 注意事項

- 保持客觀，避免誤報：含 `eval` 的瀏覽器操作 skill 屬預期行為，仍應標示「預期用途，已知風險」。
- description 與內容高度不符 → 標記 **E2 Medium**。
- 來源為官方 marketplace 時風險權重可酌降，但仍須掃描。
- 發現 Critical 問題時，報告末尾加粗標示：**強烈建議立即停用並移除此 skill**。
- 本 skill 自己的 `rules.md`、`signatures.tsv`、`tests/` 列有攻擊語句範例，掃到自己時會命中，屬預期。
