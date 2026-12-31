# cpu-bench-data

公開的 CPU 量測資料。新主機可以先按 CPU 型號找相近的環境，讀取不同執行緒數下的參考工時，再用本機實測校正。查表不會啟動測試。

[查詢用摘要](profiles.jsonl) · [逐輪計時](measurements/0001.jsonl) · [資料格式與測試方法](FORMAT.md)

## 第一批結果

表中為固定 6 億次浮點迭代的經過秒數，愈低愈快。每個配置各測 5 輪，先取各環境的中位數，再取同一條件下各環境中位數的中位數。下表只採用未額外限制 CPU 集合的 `scale` 測試。

| 處理器 | 環境樣本數 | 1 條執行緒 | 4 條執行緒 | 4 條時各環境中位數範圍 |
|---|---:|---:|---:|---:|
| AMD EPYC 9V45 | 1 | 0.9053 | 0.2392 | 僅一個樣本 |
| AMD EPYC 9V74 | 2 | 1.3136 | 0.3508 | 0.2746–0.4270 |
| Apple M5 Max | 1 | 0.9163 | 0.2626 | 僅一個樣本 |
| Intel Xeon Platinum 8573C | 2 | 3.9543 | 2.2193 | 1.1283–3.3103 |

Linux 樣本均為 x86_64、Debian 13，有 5 個可見的 vCPU，共享相當於 4 核的 CPU 時間配額。Apple M5 Max 樣本為 arm64、macOS 27，18 個邏輯 CPU，由系統排程。這些結果是特定工作在當時環境中的觀測。不同平台、主機負載和 CPU 限制會影響工時，請勿視為處理器排名或其他工作的保證速度。

## 依處理器查詢

在此目錄用 jq 查詢相同 CPU 和執行條件的所有工作執行緒數。摘要以奈秒記錄時間，以下轉為秒。

```sh
jq -s '
  map(select(.schema == 1 and .cpu == "AMD EPYC 9V74"
    and .workload == "logistic-f64-v1" and .steps == 600000000
    and .compiler == "swift-6.4.1-O" and .experiment == "scale"
    and .os == "Debian-13" and .arch == "x86_64"
    and .visible == 5 and .allowed == "0-4" and .quota == 4))
  | sort_by(.threads)
  | map({threads, samples, seconds:(.median_ns / 1e9),
         range_s:[.min_median_ns / 1e9, .max_median_ns / 1e9]})' profiles.jsonl
```

相同型號可能對應不同 CPU 配額或虛擬化環境。找不到完全相符的條件時，請明示差異，不要自動視為同一組。只有一個環境時，摘要的 MAD 為零也不能推論沒有變異。

## 重算與驗證

使用 Swift 6，在專案根目錄執行。只依賴本機檔案與 Foundation。

```sh
swift tools/catalog.swift          # 由 measurements/*.jsonl 重建 profiles.jsonl
swift tools/catalog.swift --check  # 驗證格式並確認摘要可重現
```

## 新增量測

每批新增一個四位數編號的 JSONL 檔，保留過去的批次。用同一個批次代號標示同一環境，不跨批次追蹤機器。每個條件的重複計時放在同一列。請先確認工作量、編譯條件與計算結果相符，再執行重算與驗證。

只提交規格允許的去識別化欄位。請勿上傳完整主機清單、SSH 設定、使用者或服務帳號、序號、IP、裝置識別碼、時間戳記、檔案路徑、原始終端機紀錄、憑證或可識別個人的自由文字。公開測量屬於自行回報的數據，格式檢查無法驗證實際硬體或證明資料來源。
