# Aurink 詞性機率查表(word → UPOS 機率)

離線查詢用的 word→詞性機率查表,輔助關鍵字替換決策。繁體中文與英文各一張,同格式、同交付包。

## 檔案

| 檔案 | 詞條數 | 大小 | 說明 |
|---|---|---|---|
| `aurink_pos_zh.sqlite` | 60,000 | 1.78 MB | 繁中主表(app 打包用) |
| `aurink_pos_zh.tsv` | 60,000 | 1.37 MB | 同資料純文字版(審查/diff 用) |
| `aurink_pos_en.sqlite` | 50,000 | 1.55 MB | 英文主表(app 打包用) |
| `aurink_pos_en.tsv` | 50,000 | 1.21 MB | 同資料純文字版 |
| `LICENSES.md` | — | — | 授權與 attribution(必讀) |

## 格式選擇理由

選 **SQLite**:iOS/macOS 內建 libsqlite3,零第三方依賴;`word` 為主鍵的 `WITHOUT ROWID` 表,查詢走叢集索引,單次查詢 <1ms;檔案可直接打包進 app bundle 唯讀開啟。TSV 僅供審查,不建議 runtime 使用(線性掃描)。機率存**整數百分比**(非浮點),每詞最多保留 3 個詞性(機率 <5% 的截掉),低頻長尾依證據量排序裁切以控制體積——未知詞本來就交給 on-device LLM。

## 資料格式

`pos` 表:`(word TEXT PRIMARY KEY, tags TEXT, src TEXT, orig TEXT)`

- `tags`: `UPOS:百分比`,逗號分隔,機率遞減,總和 100。例:`ADP:70,VERB:17,NOUN:13`
- `src`: 資料來源。中文 `U`=UD Chinese-GSD+HK、`M`=萌典、`J`=jieba(繁體化);英文 `E`=UD English-EWT、`M`=Moby POS
- `orig`: 來源原始標記(萌典詞類如 `名`、`動`;jieba 標記如 `n`、`a`;Moby 碼如 `N`、`V`),UD 本身即 UPOS 故不重複記錄。查表邏輯只需讀 `tags`。

## Swift 查詢範例

```swift
import SQLite3

final class POSLookup {
    private var db: OpaquePointer?
    private var stmt: OpaquePointer?

    init?(bundleURL: URL) {
        guard sqlite3_open_v2(bundleURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_prepare_v2(db, "SELECT tags FROM pos WHERE word = ?1", -1, &stmt, nil)
    }

    /// 回傳 [(UPOS, 機率 0...1)],依機率遞減;查無此詞回傳 nil(交給 LLM 處理)
    func lookup(_ word: String) -> [(tag: String, prob: Double)]? {
        sqlite3_reset(stmt)
        sqlite3_bind_text(stmt, 1, (word as NSString).utf8String, -1, nil)
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let cstr = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: cstr).split(separator: ",").compactMap { part in
            let kv = part.split(separator: ":")
            guard kv.count == 2, let pct = Double(kv[1]) else { return nil }
            return (String(kv[0]), pct / 100)
        }
    }

    deinit { sqlite3_finalize(stmt); sqlite3_close(db) }
}
```

使用:`POSLookup(url)!.lookup("把")` → `[("ADP", 0.70), ("VERB", 0.17), ("NOUN", 0.13)]`

## 合成方法

- **UD 語料**(繁中 GSD+HK / 英文 EWT,train+dev+test):統計各詞 surface form 的 UPOS 出現次數,直接作為機率證據。
- **萌典**(重編國語辭典修訂本):取有標詞類的義項(28,555 筆義項 / 8,803 詞),詞類對映 UPOS(名→NOUN、動→VERB、形→ADJ、副→ADV、介→ADP、連→CCONJ、助→PART、代→PRON、數→NUM、量→NOUN、歎→INTJ、擬→X、綴→PART);每義項 1 票、權重 = 5 次語料觀測,與 UD 計數相加後歸一化。
- **jieba**:簡轉繁(OpenCC `s2twp`)後對映 ICTPOS→UPOS;**只在 UD/萌典都沒有該詞時補覆蓋**(此時單一詞性、機率 100%)。
- **英文**:EWT 計數 + Moby POS 碼對映(N/p/h→NOUN、V/t/i→VERB、A→ADJ、v→ADV、C→CCONJ、P→ADP、!→INTJ、r→PRON、D/I→DET),同樣 5 倍權重混合;Moby-only 詞補覆蓋。
- 衝突處理原則:繁體來源(UD 繁體/萌典)優先於 jieba;UD 與萌典之間以加權票數決勝(語料證據多的詞以 UD 為主,罕見詞萌典 5 倍權重較有影響力)。

## 自檢數字

**中文表(60,000 條)**
- 來源覆蓋:UD 20,730 詞、萌典 8,803 詞、jieba 補 32,134 詞(jieba 繁體化共 342,156 詞,其中 18,173 詞因繁體來源優先而未採用)
- 衝突統計:UD∩萌典 1,667 詞中 top-1 詞性不同 1,082 詞(65%,多為 名/動 兼類);jieba 與繁體來源 top-1 相左被捨棄 6,270 詞
- 語料覆蓋率:GSD train 詞元 100%
- 抽樣:電腦 `NOUN:100`、美麗 `ADJ:83,PROPN:17`、把 `ADP:70,VERB:17,NOUN:13`、跑步 `VERB:100`

**英文表(50,000 條)**
- 來源覆蓋:EWT 12,214 詞(另有 6,931 個只出現 1 次的 EWT 長尾詞被體積上限裁掉)、Moby 補 37,786 詞
- 衝突統計:EWT∩Moby 11,331 詞中 top-1 不同 5,037 詞(44%),以加權票數決
- 語料覆蓋率:EWT train 詞元 95.5%
- 抽樣:run `VERB:86,NOUN:14`、beautiful `ADJ:100`、the `DET:100`、quickly `ADV:100`、computer `NOUN:100`

## 備註

- 原指定的 UD Chinese-**GSDTraditional** 已從 GitHub 移除且從未進入 UD 正式 release;其內容即今日的 **UD Chinese-GSD**(2021 年起該 treebank 本體改為繁體,簡體版獨立為 GSDSimp)。已驗證所用 v2.9 語料為繁體(們 402 次 / 们 0 次),等同原指定來源,授權同為 CC BY-SA 4.0。另加入 UD Chinese-HK(繁體,香港)一併統計。
- 萌典修訂本僅約 13% 義項標有詞類,故其貢獻以常見字詞為主;若要更完整的辭典詞性覆蓋,可再納入「國語辭典簡編本」(g0v/moedict-data-csld,同為教育部 CC BY-ND 3.0 TW)。
- 產生腳本:`postable/build.py`(需 Python 3 + `opencc-python-reimplemented`)。
