# Aurink 詞性機率查表（aurink_pos_zh）— 來源與授權

App 內建的繁體中文詞性機率查表，用來輔助關鍵字替換決策
（這個詞在這句話裡是專有名詞還是一般詞）。

| 項目 | 值 |
|---|---|
| 檔案 | `iOS/Resources/aurink_pos_zh.sqlite`、`macOS/Resources/aurink_pos_zh.sqlite`（兩份 byte-identical） |
| 大小 | 1,871,872 bytes |
| 詞條 | 60,000 |
| 格式 | SQLite `WITHOUT ROWID` 表 `pos(word TEXT PRIMARY KEY, tags TEXT, src TEXT, orig TEXT)`，唯讀開啟 |
| 整體授權 | **CC BY-SA 4.0**（因含 UD 語料衍生統計，ShareAlike） |
| 原始交付包 | `aurink_pos_tables.zip`（不進版控，見 .gitignore） |

## 授權與 attribution（必讀）

全文見 [LICENSES.md](LICENSES.md)（原包內容）與專案根的
`Shared/Keywords/THIRD_PARTY_LICENSES.txt`。

App「關於」頁建議貼的文字：

> 詞性資料：本 App 內建之中文與英文詞性機率查表，以 CC BY-SA 4.0 授權釋出，
> 資料來源包含：Universal Dependencies 語料庫（UD Chinese-GSD、UD Chinese-HK、
> UD English-EWT，https://universaldependencies.org/，CC BY-SA 4.0）；
> 教育部重編國語辭典修訂本（萌典，https://github.com/g0v/moedict-data，CC BY-ND 3.0 TW）；
> jieba 結巴斷詞（https://github.com/fxsjy/jieba，MIT License，Copyright (c) 2013 Sun Junyi）；
> Moby Part-of-Speech（Grady Ward，公有領域）。

## 使用方式

- 檔案原樣進 App bundle（iOS 與 macOS 各一份），**不修改**——CC BY-SA 允許再散布，
  但修改後的版本也必須以 CC BY-SA 4.0 釋出；我們不修改，所以直接散布原檔。
- 只讀 `pos` 表的 `word` / `tags` 欄：`tags` 是 `UPOS:百分比` 逗號分隔、機率遞減。
- **不進鍵盤擴充**：檔案放在 `iOS/`、`macOS/` 底下，`Shared/` 會一併編進
  `AurinkKeyboard.appex`，所以詞性表刻意不放 `Shared/`。
- 英文表 `aurink_pos_en.sqlite` 目前沒有用途（英文關鍵字走字母距離），未打包。

## `tags` 怎麼讀

```
質疑  -> VERB:55,NOUN:45      （一般詞，不能當人名改寫）
中山  -> PROPN:100            （專有名詞：兩邊都是名字，不猜）
窗口  -> NOUN:100
```

`KeywordPOS`（`Shared/Keywords/KeywordPOS.swift`）負責唯讀查詢；
`KeywordUsageClassifier` 用它判斷：PROPN → 不猜、其餘已知詞 → 一般詞、
查無 → 交給語法規則。
