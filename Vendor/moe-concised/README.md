# 教育部《國語辭典簡編本》— 授權與資料來源

本目錄記錄 App 使用的中文詞表來源。**資料內容不修改**，只取欄位與排序。

## 姓名標示（依授權條款要求）

> 中華民國教育部（Ministry of Education, R.O.C.）。《國語辭典簡編本》
> （版本編號：2014_20260929）網址：http://dict.concised.moe.edu.tw/

## 授權

「創用CC－姓名標示－禁止改作 3.0 臺灣授權條款」（CC BY-ND 3.0 TW）。
全文見 [USAGE-CC-BY-ND-3.0-TW.txt](USAGE-CC-BY-ND-3.0-TW.txt)（官方使用說明，原樣保留）。

重點：

- 允許重製、散布、傳輸，包含商業利用。
- **不得修改個別條目的詞目、部首、筆畫、字形、音讀、釋義**，也不得轉為簡化字。
- 「不涉及更改個別條目所有內容之調整行為」不受上述限制 —— 取欄位、排序、
  格式轉換屬於此類，因此可以產生查詢用的索引。
- 散布時必須**完整保留使用說明**，並標示版本與網址。

## 資料版本

| 項目 | 值 |
|---|---|
| 版本編號 | `2014_20260929` |
| 官方檔名 | `dict_concised_2014_20260929.xlsx` |
| 詞目數 | 44,446 |
| 下載頁 | https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/dict_concised_download.html |
| 詞典網址 | http://dict.concised.moe.edu.tw/ |

原始 xlsx 不進版控（7 MB 二進位檔）；用下列指令重新取得並產生索引。

## 產生查詢表

```sh
# 1. 取得官方匯出（版本編號請沿用上表，勿自行改版）
#    從下載頁取得 dict_concised_2014_20260929.xlsx，放在專案根目錄

# 2. 產生 TSV（欄位：詞目 \t 注音一式 \t 漢語拼音，依詞目排序）
python3 scripts/moe-lexicon.py \
  dict_concised_2014_20260929.xlsx \
  build/moe/moe_concised.tsv
```

產物只保留官方欄位原值，不新增、不改寫任何條目內容。

## 出貨注意

1. App bundle 內必須包含本目錄的 `USAGE-CC-BY-ND-3.0-TW.txt`（完整使用說明）。
2. 「關於／授權」畫面要顯示上面的姓名標示與版本編號。
3. 詞表檔只放 App（與 macOS）target，不要放進鍵盤擴充（鍵盤不做關鍵字判斷）。
