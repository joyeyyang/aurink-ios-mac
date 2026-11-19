#!/usr/bin/env python3
"""把教育部《國語辭典簡編本》官方 xlsx 匯出轉成 App 用的查詢表。

授權：創用CC－姓名標示－禁止改作 3.0 臺灣（CC BY-ND 3.0 TW）。
     個別條目的詞目、音讀、釋義等內容不得修改；本腳本只做「取欄位 + 排序」
     這類不涉及更改條目內容的調整，並保留版本資訊。

用法：
   python3 scripts/moe-lexicon.py dict_concised_2014_20260929.xlsx build/moe/moe_concised.tsv
   python3 scripts/moe-lexicon.py dict_concised_2014_20260929.xlsx build/moe/moe_headwords.txt --headwords-only

輸出（UTF-8、Tab 分隔、無表頭、依詞目排序）：
   字詞名 \t 注音一式 \t 漢語拼音

`--headwords-only` 只輸出詞目一欄（每行一個、排序），給 App當「已知為詞」的白名單。
兩種輸出都只是取欄位與排序，不更動任何條目內容。

只依賴 Python 標準函式庫（zipfile + ElementTree），不需 openpyxl。
"""
import sys
import zipfile
import xml.etree.ElementTree as ET

NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"

# 官方 xlsx 的欄位（見 workbook 第一列）
COLS = {"word": "A", "bopomofo": "G", "pinyin": "J"}


def shared_strings(z):
    out = []
    for _, el in ET.iterparse(z.open("xl/sharedStrings.xml"), events=("end",)):
        if el.tag == NS + "si":
            out.append("".join(t.text or "" for t in el.iter(NS + "t")))
            el.clear()
    return out


def rows(z, ss):
    for _, el in ET.iterparse(z.open("xl/worksheets/sheet1.xml"), events=("end",)):
        if el.tag != NS + "row":
            continue
        cells = {}
        for c in el.iter(NS + "c"):
            col = "".join(ch for ch in c.get("r", "") if ch.isalpha())
            v = c.find(NS + "v")
            if v is None or v.text is None:
                continue
            cells[col] = ss[int(v.text)] if c.get("t") == "s" else v.text
        yield cells
        el.clear()


def clean(value):
    """只去掉 xlsx 的換行編碼與前後空白，不改動字串內容。"""
    if value is None:
        return ""
    return value.replace("_x000D_", "").replace("\r", "").strip()


def main():
    args = [a for a in sys.argv[1:] if a != "--headwords-only"]
    headwords_only = "--headwords-only" in sys.argv[1:]
    if len(args) != 2:
        print(__doc__)
        return 1
    src, dst = args

    with zipfile.ZipFile(src) as z:
        ss = shared_strings(z)
        entries = {}
        for cells in rows(z, ss):
            word = clean(cells.get(COLS["word"]))
            if not word:
                continue
            # 同一詞目可能有多個音讀（多音字），保留第一筆，避免重複。
            if word in entries:
                continue
            entries[word] = (clean(cells.get(COLS["bopomofo"])),
                             clean(cells.get(COLS["pinyin"])))

    import os
    os.makedirs(os.path.dirname(dst) or ".", exist_ok=True)
    with open(dst, "w", encoding="utf-8") as f:
        for word in sorted(entries):
            if headwords_only:
                f.write(word + "\n")
            else:
                bpmf, pinyin = entries[word]
                f.write(f"{word}\t{bpmf}\t{pinyin}\n")

    print(f"詞目 {len(entries)} 筆 -> {dst}")
    print("授權：CC BY-ND 3.0 TW，中華民國教育部《國語辭典簡編本》（2014_20260929）")
    print("散布時必須完整保留使用說明，並標示版本與網址 http://dict.concised.moe.edu.tw/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
