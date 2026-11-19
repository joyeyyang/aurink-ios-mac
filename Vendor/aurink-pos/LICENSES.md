# 授權聲明(LICENSES)

本查表(`aurink_pos_zh.sqlite` / `aurink_pos_en.sqlite` 及對應 TSV)由以下來源合成。

## 整體授權

**本合成查表整體以 Creative Commons「姓名標示—相同方式分享 4.0 國際」(CC BY-SA 4.0)釋出。**
原因:表中包含 Universal Dependencies 語料庫的衍生內容(詞性頻率統計),依其 CC BY-SA 4.0 的 ShareAlike(相同方式分享)條款,衍生作品須以相同條款釋出。在 app 中發布或修改本表時,須附上本授權聲明、標示來源(見下方 attribution 文字),並以 CC BY-SA 4.0 提供修改後的表。

- CC BY-SA 4.0 授權全文:https://creativecommons.org/licenses/by-sa/4.0/legalcode
- 中文說明頁:https://creativecommons.org/licenses/by-sa/4.0/deed.zh-hant

## 各來源

### 1. Universal Dependencies(繁中表、英文表)

- **UD Chinese-GSD**(v2.9,繁體中文;即原 GSDTraditional 之現行名稱)+ **UD Chinese-HK**(v2.9,繁體中文)
  - 來源:https://github.com/UniversalDependencies/UD_Chinese-GSD 、 https://github.com/UniversalDependencies/UD_Chinese-HK
  - 下載:UD 2.9 release, http://hdl.handle.net/11234/1-4611
  - 授權:CC BY-SA 4.0(見各 treebank 內 LICENSE.txt)
- **UD English-EWT**(v2.9)
  - 來源:https://github.com/UniversalDependencies/UD_English-EWT
  - 授權:CC BY-SA 4.0

### 2. 萌典 moedict-data(繁中表)

- 資料:教育部《重編國語辭典(修訂本)》,g0v 專案轉換為機器可讀 JSON
- 來源:https://github.com/g0v/moedict-data
- 授權:創用CC「姓名標示—禁止改作」臺灣 3.0 版(CC BY-ND 3.0 TW)
  - 授權全文:https://creativecommons.org/licenses/by-nd/3.0/tw/legalcode
  - 依教育部之解釋(moedict-data README 所載):禁止改作之標的為文字資料本身,**不限制格式轉換及後續應用**;本表僅擷取詞條之詞類標記並轉換為 UPOS 格式,屬格式轉換,不構成改作。
  - 依條款須標示出處:**「教育部重編國語辭典修訂本」**
  - (g0v 轉換之編輯著作權由 @kcwu 以 CC0 釋出。)
- 注意:以上為教育部對「格式轉換」之解釋;若日後改為大量重組辭典釋義文字,可能超出此範圍,建議再行確認。

### 3. jieba 結巴斷詞(繁中表)

- 資料:`dict.txt` 詞典(詞性標記),經 OpenCC 簡轉繁
- 來源:https://github.com/fxsjy/jieba
- 授權:MIT License,Copyright (c) 2013 Sun Junyi
  - 授權全文:https://github.com/fxsjy/jieba/blob/master/LICENSE
- OpenCC(轉換工具,Apache License 2.0)僅用於產生本表,其工具本身未併入產品。

### 4. Moby Part-of-Speech(英文表)

- 資料:Moby Part-of-Speech II,Grady Ward 編纂,Project Gutenberg #3203
- 來源:https://www.gutenberg.org/ebooks/3203
- 授權:**公有領域(Public Domain)**,無須標示(自願標示如下)。

## App「關於」頁建議 attribution 文字(可直接貼上)

> 詞性資料:本 App 內建之中文與英文詞性機率查表,以 CC BY-SA 4.0 授權釋出,資料來源包含:
> ・Universal Dependencies 語料庫(UD Chinese-GSD、UD Chinese-HK、UD English-EWT,https://universaldependencies.org/,CC BY-SA 4.0)
> ・教育部重編國語辭典修訂本(萌典,https://github.com/g0v/moedict-data,CC BY-ND 3.0 TW)
> ・jieba 結巴斷詞(https://github.com/fxsjy/jieba,MIT License,Copyright (c) 2013 Sun Junyi)
> ・Moby Part-of-Speech(Grady Ward,公有領域)

英文版:

> Part-of-speech data: The built-in Chinese and English POS probability tables are released under CC BY-SA 4.0 and derived from: Universal Dependencies treebanks (UD Chinese-GSD, UD Chinese-HK, UD English-EWT, https://universaldependencies.org/, CC BY-SA 4.0); 教育部重編國語辭典修訂本 via moedict (CC BY-ND 3.0 TW); jieba (MIT License, Copyright (c) 2013 Sun Junyi); Moby Part-of-Speech (Grady Ward, public domain).
