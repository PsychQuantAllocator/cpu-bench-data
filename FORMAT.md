# 資料格式 v1

每行一個 JSON 物件，UTF-8。時間均為整數奈秒，彙整中位數時可能有小數。原始量測位於 `measurements/NNNN.jsonl`，衍生查詢檔為 `profiles.jsonl`。

| 欄位 | 定義 |
|---|---|
| schema | 整數 1 |
| workload、compiler | 工作識別及編譯條件。第一批為 logistic-f64-v1、swift-6.4.1-O |
| cpu、os、arch | 正規化的 CPU 型號、作業系統與主要版本、架構 |
| visible | 環境向程式顯示的邏輯 CPU 數量。第一批 Linux 編號為 0 到 4 |
| quota | 環境每秒可用 CPU 秒的上限。null 表示沒有可比的限額讀值，不代表配額是零 |
| experiment | 測試別名，見下表 |
| allowed | 允許的邏輯 CPU 編號。單顆用數字字串，範圍含首尾，os 代表交由系統排程 |
| threads | 實際啟動的工作執行緒數，不含等待中的主執行緒 |
| steps | 全部工作執行緒合計的迭代數 |
| sample | 僅用於量測檔。在單一批次中以 1 至 3 個大寫字母區分環境，與連線名稱無關 |
| elapsed_ns | 僅用於量測檔。同一條件各次的經過奈秒，依執行順序排列 |

摘要以除了 sample 和 elapsed_ns 之外的上述欄位分組。每個批次內每個環境在相同條件下只有一列。先取該列各次耗時的中位數，再跨環境樣本計算下列欄位。偶數個值時取中間兩值的平均。

| 摘要欄位 | 定義 |
|---|---|
| samples、runs | 批次與環境代號的組合數、計時總次數。跨批次的環境數不一定等於不同實體主機數 |
| median_ns | 各環境中位數的中位數 |
| min_median_ns、max_median_ns | 各環境中位數中的最小值與最大值 |
| mad_ns | 各環境中位數對 median_ns 的絕對偏差中位數，未乘常數 |

## 第一批實驗

| experiment | 說明 | 計時次數 |
|---|---|---:|
| pin | 五個 Linux 環境，單條工作執行緒逐顆固定到各 vCPU，輪替起點 | 125 |
| scale | 五個 Linux 環境與一個 macOS 環境，完整 CPU 集合，1 到 5 條工作執行緒 | 150 |
| grid | 在同一 Linux 環境交錯測試 CPU 0 到 c−1，c 為 1 至 4，執行緒為 1 至 5 | 100 |
| affinity | 在同一 Linux 環境固定 4 條執行緒，交錯比較 0–4、0–3、1–4 三個允許集合 | 15 |

第一批每組各有五次有效計時。Linux 的時間配額一直維持 4，grid 僅改變排程集合，沒有量到不同 cgroup 配額。不同實驗分開執行，因此即使有相同的 CPU 集合與執行緒數，仍保留不同的 experiment。

## logistic-f64-v1 重現方式

使用 Swift 6.4.1 最佳化編譯，Linux 為靜態 x86_64 執行檔，macOS 為 arm64。以 IEEE 754 Double 按下列順序執行，不開啟快速數學近似。每組先暖身，固定總工作量，使用單調時鐘，從啟動 pthread 工作執行緒之前量到全部 join 並加總結束。不含傳輸、連線、結果核對或輸出。

```text
N = 120 for pin, 600 otherwise
worker j = 0 … t-1
    subtotal = 0
    for i in floor(N*j/t) ..< floor(N*(j+1)/t)
        x = ((i mod 120) + 1) / 123.0
        repeat 1,000,000 times
            x = (3.97 * x) * (1.0 - x)
        subtotal += x
sum subtotals in worker order
```

檢查總和必須有限，且與 71.66807370881004 × (N / 120) 的絕對差小於 0.000001。檢核不合格的試跑已排除。資料只代表這一種浮點工作，不宜直接拿來估算編譯、矩陣運算或 GPU 工作的秒數。
