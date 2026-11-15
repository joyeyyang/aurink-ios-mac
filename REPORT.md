# Aurink — 建置、測試、優化報告

日期:2026-11-15
分支:`integration`(起點 `3bc8fb0`,終點 `94c6202`,7 個 commit)
環境:Xcode 26.5、iOS 26.5 / 26.0 / 18.6 模擬器、macOS 26

---

## 0. 結論

兩個 scheme(iOS / macOS)都能編譯,三個 selftest 全過,**整條
「錄音 → 辨識 → 改寫 → 貼上」在 iOS 與 macOS 都已經跑通**——用假引擎。
真引擎的接縫(`LlamaBridge`)與載入路徑都寫好並修好了一個會讓它永遠找不到模型的
bug,剩下的是把 llama.cpp 連結進來、把權重放上裝置。

| 驗證項目 | 結果 |
| --- | --- |
| `Aurink-iOS` Debug(iOS Simulator) | BUILD SUCCEEDED |
| `Aurink-macOS` Debug(macOS) | BUILD SUCCEEDED |
| `Aurink-iOS` Release(`generic/platform=iOS`,CI 的組法) | BUILD SUCCEEDED |
| `Tests/KeywordsSelfTest` | ALL OK(recall 15/15、traps 18/18) |
| `Tests/StoreSelfTest` | ALL PASS |
| `Tests/KeywordSelfTest`(layers) | ALL PASS |
| iOS 全畫面走查(4 tab + 5 子畫面 + 小機型) | 見 `screenshots/review/` |
| macOS 全 tab + 選單列 + 浮動面板 + 貼上 | 見 §5 |

---

## 1. 修了什麼

### 1.1 編譯(步驟 1)

**`Shared/Audio/WhisperASREngine.swift:30`** — `static let candidateThreshold = 0.55""`
多一個引號,已修成 `0.55`。修完兩個 scheme 都過,沒有其他編譯錯誤。

**`Vendor/whisper.xcframework` 不在 repo 裡,但專案無條件連結它,所以照 README 走也編不過。**
跑 `scripts/fetch-whisper.sh`(195 MB,有 `ios-arm64_x86_64-simulator` slice)之後
就通了。這個目錄不該進版控,已加進 `.gitignore`;CI 的 `build.yml` 本來就會先抓。

### 1.2 UI 走查發現的缺陷(步驟 2)

**`KeywordEditorScreen` 完全不是這個 App 的樣子。** 它是原生的
`NavigationStack + List + 綠色系統 Toggle`,灰色 sheet 底,跟其他畫面的
ink-on-paper 完全是兩個產品。已改寫成跟 `ModelManagerView` 同一套語言:
襯線標題 + mono 的「完成」、`MonoCaption` 區塊標題、`InkRule` 分隔線、
`InkSwitch`、外框輸入框。滑動刪除改成明確的「刪除」連結(可發現性、而且
macOS 也能用)。

**會議底部列被切掉。** `MeetingView.bottomBar` 只有 `.padding(.top, 12)`,
在 iOS 上「說話者 N 位 · N 段 / 匯出 / 新會議」會貼齊 tab bar 的分隔線、
字的下緣被裁掉。加了 `.padding(.bottom, 12)`。

**App 自己結束的錄音,結果不會給使用者看。** 只有「再按一次」才會開結果
sheet(`onStop`)。「靜音自動停止」和「120 秒上限」走到同一個 `stop()`,卻
不會開 sheet——使用者講完話、停頓,東西就消失了。`RecordTab` 現在記住
「這次錄音是自己開始的」,結果回來就開 sheet;鍵盤橋接啟動的錄音不會搶畫面。

**麥克風被拒絕時畫面完全沒反應。** `RecorderPhase.failed` 沒有任何畫面
顯示,使用者只看到「待命」,會以為按鈕壞了。現在錄音畫面會顯示「無法錄音」
加完整訊息。

### 1.3 錄音路徑的兩個真 bug(步驟 5)

**開頭的聲音會被丟掉。** `beginCapture()` 先開麥克風、才把
`engine.load()` + `engine.start()` 排進 worker。而 `ASREngine.start()` 會清空
引擎的 sample buffer——所以「載入模型那 1 秒內講的話」全部被清掉。第一次錄音
尤其明顯。現在順序反過來:先把引擎載好、武裝好,才開麥克風;`準備中` 因此
會多停一下載入時間,但一個字都不會掉。`cancel()` 在載入中按到也有 phase
檢查會正確中止。

**錄音時鐘會越跑越慢。** ticker 是 `elapsed += 0.1` 每次醒來加一次,但
`Task.sleep` 只保證「至少」睡那麼久,所以顯示的秒數、以及 `stop()` 存進
history 的長度,都會比實際音訊短。改成從 `startedAt` 算 wall clock。
驗證:回報 `00:04` 的那次,spool 出來的 WAV 是 4.55 秒,一致。

### 1.4 效能(步驟 5)

**第一次聽寫會在 main thread 卡約 30 ms。** `KeywordLayer.correct()` 在
main actor 上跑,而它會觸發兩個 lazy table:keyword store(讀檔 + 一次性
seed/migration)和 `PinyinTable`(base64 blob 解碼成 codepoint 字典)。
新增 `KeywordLayer.warmUp()`,在啟動時丟到 utility task 先建好。
實測那次校正從 27–34 ms 降到 **4.7–5.9 ms**。

**重繪範圍。** 10 Hz 的 `elapsed` 更新會讓整個錄音畫面重新求值;`InkWave`
還在它的 `Canvas` closure 裡每次重新產生約 100 根偽隨機條。時鐘現在獨立成
`RecordingClock` 子 view(`@Observable` 是 per-view 追蹤,所以只重繪一行
文字),`InkWave` 的形狀只算一次(輸出完全不變)。

### 1.5 模型層(步驟 6)—— 這是「接上模型就能用」的主體

**模型介面** 從四條沒解釋的 Qwen 列,改成明確的兩級產品線:

- **Aurink 1 Light(0.8B)** — 最快、最省記憶體
- **Aurink 1 Pro(2B)** — 預設

`AurinkModelID` 把「級別」對到 `ModelCatalog` 的項目,所以挑選器、下載器、
載入引擎三者不可能對不上(以前選項、下載路徑、引擎找檔是三個獨立的地方)。
原本多出來的 Q5 / 4B 沒刪,標成「替代」留在 其他 GGUF。

**`LlamaBridge` 就是那個可替換的協定**,現在有三個實作:

| 實作 | 狀態 |
| --- | --- |
| `LlamaCppBridge` | 真的 llama.cpp,尚未連結。檔案裡寫清楚要補什麼、順序是什麼。沒連結時丟 `notLinked`,這正是讓 App 退回規則潤飾的機制 |
| `FakeLlamaBridge` | 示範模式用的假引擎,同一個協定,產出形狀符合 `PolishPrompts` 的要求(去贅字、一行一個重點) |
| `PolishModelLocator` | 改成用**選中的 catalog 項目**去 `AppPaths.modelsDir` 解析 GGUF |

`PolishModelLocator` 這個順手修掉的 bug 很重要:它原本掃的兩個目錄
(`group/Models`、`Documents/Models`)**都不是下載器寫入的地方**
(`AppPaths.modelsDir`),而且只掃最上層——但所有檔案都在 `llm/` 底下。
所以就算使用者把 1.2 GB 的模型抓完,**引擎也永遠找不到**,會一直用規則潤飾。

**示範模式**(`AurinkDemoMode`,預設關,或 `-aurinkDemo YES`):
`DemoASREngine` + `FakeLlamaBridge`,把整條鏈跑通。它產出的每一格都標
「示範」並帶 caveat——這個 App 的規則是「不會無聲地編造逐字稿」,假引擎也
一樣。設定裡有開關(在 示範 區塊),切換後**下一支錄音就生效**不用重開
(`ASREngineChoice` 每支錄音重新檢查;真的 GGUF 仍然只載入一次、重複使用)。

### 1.6 順手抓到的兩個 dispatch bug

**`isSimulated` / `displayName` 原本只寫在 protocol extension 裡,不是
protocol requirement。** 而 bridge 一律以 `any LlamaBridge` 持有,這時
extension-only 的成員是**靜態分派**,永遠讀到預設值——所以假引擎永遠是
「不可用」,App 一直退回規則潤飾。改成 protocol requirement 後才對。
這個 bug 會在真的 bridge 接上時再咬一次,值得記著。

### 1.7 浮動面板(步驟 4)

`MacFloatingPanel`:borderless `NSPanel`,`.statusBar` level、所有 Space
可見,錄音期間顯示狀態、即時文字(最多兩行)、真實麥克風 level 表、時鐘、
`⌥Space 停止` 提示。**它是 non-activating(`canBecomeKey` 回 false)**,
這點是關鍵:前景 App 保持焦點,`MacPaster` 合成的 Cmd+V 才會貼到使用者
原本在打字的地方而不是 Aurink。可拖曳,每次出現會放到滑鼠所在螢幕的下方
中央。可見性由觀察 `RecorderModel.phase` 驅動,所以熱鍵啟動和視窗啟動都
會有。

### 1.8 驗證用的工具

`scripts/` 底下加了幾個 review 用的輔助(不在 App target 裡):
`simtap.sh` / `simdrag.sh`(用真的 CGEvent 點擊/拖曳模擬器——`simctl`
沒有 tap 指令)、`mactap.swift` / `mackey.swift`(底層的 event poster)、
`macwindows.swift`(列出視窗,讓 `screencapture -l` 只抓單一視窗,不會把
桌面其他東西或系統對話框拍進去)。

---

## 2. 截圖

全部在 **`screenshots/review/`**,`README.md` 有逐張說明。重點:

**iOS — iPhone 17 Pro Max**

- `ios-keyword-editor.png` — 關鍵字編輯器改版後(修正前是灰色原生 List + 綠色開關)
- `ios-meeting-summary.png` — 底部列修正後,不再被 tab bar 切掉
- `ios-result-demo.png` — 完整鏈路:原文(帶贅字)→ 潤飾(三個 bullet),
  標 `示範 · Aurink 1 Pro` 並帶誠實的 caveat
- `ios-settings.png` / `ios-models.png` — Aurink 1 Light / Pro 兩級
- `ios-small-device-*.png` — iPhone 17e(390×844)版面正常

**macOS**

- `mac-floating-panel.png` — 新面板:錄音中 + 即時文字 + level 表 + 時鐘
- `mac-menubar-popover.png` — 選單列 `聽` 的 popover
- `mac-history.png` — 真的聽寫歷史(示範模式產生的)
- `mac-record.png` / `mac-meeting.png` / `mac-settings.png`

**螢幕錄製權限對話框擋在中間** 的那兩張就不附了:那是我這邊的
`screencapture` 觸發的系統提示,不是 App 的問題。也因此 macOS 的截圖全部
改用 `screencapture -l <window id>`,只抓 App 自己的視窗。

---

## 3. 還剩什麼

### 3.1 模型還沒真的接上(照原計畫)

1. **llama.cpp 尚未連結。** `LlamaCppBridge.generate` 走 `#if canImport(llama)`
   的 `else` 分支,丟 `notLinked`。要落地的兩種走法寫在檔案註解裡:
   加 `ggml-org/llama.cpp` 的 SPM product,或照 whisper 的方式 vendor
   hushkey 的 C core。連結後 `AurinkEngineFactory` / `PolishModel` 都是**一行**
   的改動。
2. **Whisper 權重沒下載**(`ggml-small-q5_1.bin`,190 MB)。xcframework 已連結、
   `WhisperASREngine` 有編進 binary,但真辨識沒在裝置上跑過。
3. **sherpa-onnx(Dolphin)完全沒抓**,所以 `SherpaASREngine` 目前是「會丟
   notInstalled」的替身。`scripts/fetch-sherpa.sh` 自己的註解就說沒在 CI 驗證過。

### 3.2 已知但沒動的

4. **深色模式:App 強制 light。** `iOS/AurinkApp.swift`、`macOS/AurinkMacApp.swift`
   以及各 sheet 都 `.preferredColorScheme(.light)`。切到系統深色時畫面完全
   不變(見走查)。這跟「黑白編輯風」的定位一致,但等於沒有深色模式。
5. **Swift 6 併發警告 74 條**(Swift 5 模式下都還是警告):`@Sendable`
   closure 捕捉非 Sendable 的 `engine` / `AudioSpool`、async 脈絡裡用
   `NSLock`、`allowBluetooth` 已棄用。都是既有寫法,我沒動以免 diff 失焦,
   但升 Swift 6 之前要處理。
6. **會議 概要 裡夾了一行 meta**:`RuleBasedSummarizer` 把
   「N 位說話者 · mm:ss · N 段」串進 overview 字串,所以它跟摘要本文擠在
   同一段。建議拉出來當獨立的 `MonoCaption`。
7. **歷史沒連到音檔。** `RecordingResult.wavURL` 有存,但 `HistoryStore` 只
   留文字;spool 只按「最近 20 支」清,跟歷史對不起來。
8. **模型下載沒實測。** 我沒有真的去抓 1.2 GB 的 GGUF;sha256 / 大小驗證的
   邏輯有 `StoreSelfTest` 覆蓋,但端到端下載沒跑過。
9. **iPhone SE 測不到**:這台機器上沒有 SE 的 runtime,最小可用是 390×844
   (iPhone 17e)。README 說要能撐到 SE(375×667)。
10. **會議的模式目前是規則式**;`MeetingSummarizing` 是留給模型的接縫,
    還沒接。

---

## 4. 需要你決定的事

1. **示範模式要不要出現在正式版?** 現在它在設定裡有個 示範 區塊(預設關),
   讓整條鏈可以在沒有權重時被看見與驗收。另一個選項是收進 `#if DEBUG`。
   我傾向留著但由你決定——它會讓 App 看起來像有模型。
2. **llama.cpp 走哪條路?** SPM 加 `ggml-org/llama.cpp`,還是照 whisper 的
   方式 vendor hushkey 的 C core?前者維護簡單,後者跟現有 `Vendor/` 一致。
3. **深色模式**:維持 light-only,還是要一組深色 palette?(需要新增
   `Palette` 的 dark 變體並拿掉 `preferredColorScheme`。)
4. **whisper.xcframework 要不要進版控?** 我選了「不進版控 + CI 抓」,因為
   195 MB。如果你希望 clone 就能編,就要接受這個大小(或改用 Git LFS)。
5. **Bundle ID / Team**:專案現在是 `com.joyeyyang.aurink.*` +
   `DEVELOPMENT_TEAM = 7S48J3H2N2`。要裝到實機得換成你的。
6. **macOS 的貼上是關沙箱 + 需要輔助使用權限**(`ENABLE_APP_SANDBOX = NO`、
   `AXIsProcessTrusted`)。要上架 Mac App Store 的話這條路走不通,得改成
   別的插入方式。要繼續走這條嗎?
7. **要不要移除 替代 · 2B Q5 / 替代 · 4B Q4 這兩條?** 你只要兩個選項,我把它
   們標成「替代」留著以免少掉下載能力。要乾淨的兩項就刪。
8. **`screenshots/review/` 要不要留在 repo?** 現在進版控了(20 張 PNG,
   ~2 MB)。若只要報告不進 repo,我可以改成放外面。
9. **我這邊的權限提示**:這次 macOS 跳出「opencode 要求螢幕錄製」的系統
   對話框(因為我用了 `screencapture`),它一度擋住 GUI 自動化,我沒有幫
   你按「允許」。要不要授權、或之後要不要我用別的方式截圖,由你決定。
   (App 本身的麥克風/輔助使用權限在測試機上已具備,貼上因此能驗證成功。)
