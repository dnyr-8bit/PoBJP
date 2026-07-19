#!/usr/bin/env python3
r"""Modules/Main.lua の WrapString パッチ

スキル説明などの長文を、翻訳してから折り返す。PoB本来の WrapString は
英語を空白区切りで折り返してから各行を描画するため、日本語辞書 (全文一致)
に当たらず未翻訳になる。このパッチは冒頭で str を翻訳し、翻訳結果に
非ASCII (日本語) が含まれる場合は文字幅ベースで折り返す分岐を追加する。

- 英語のみの文字列は従来パス (str は変化せず、挙動は完全に元のまま)
- 挿入行は全て JP-HOOK マーカー付き → 全除去で原文へ完全復帰 (自己整合)
"""
MARKER = "-- JP-HOOK"

INSERT_AFTER = "\tfunction main:WrapString(str, height, width)\n\t\twipeTable(wrapTable)"

BLOCK = "\n".join([
    '\t\tif JpTranslate then str = JpTranslate(str) end -- JP-HOOK',
    '\t\tif str:find("[\\128-\\255]") then -- JP-HOOK: 日本語は文字幅ベースで折り返す',
    '\t\t\tlocal line, i, n = "", 1, #str -- JP-HOOK',
    '\t\t\twhile i <= n do -- JP-HOOK',
    '\t\t\t\tlocal b = str:byte(i) -- JP-HOOK',
    '\t\t\t\tlocal clen = b < 0x80 and 1 or (b < 0xE0 and 2 or (b < 0xF0 and 3 or 4)) -- JP-HOOK',
    '\t\t\t\tlocal ch = str:sub(i, i + clen - 1) -- JP-HOOK',
    '\t\t\t\tif ch == "\\n" then -- JP-HOOK',
    '\t\t\t\t\tt_insert(wrapTable, line); line = "" -- JP-HOOK',
    '\t\t\t\telseif DrawStringWidth(height, "VAR", line .. ch) > width and line ~= "" then -- JP-HOOK',
    '\t\t\t\t\tt_insert(wrapTable, line); line = ch -- JP-HOOK',
    '\t\t\t\telse -- JP-HOOK',
    '\t\t\t\t\tline = line .. ch -- JP-HOOK',
    '\t\t\t\tend -- JP-HOOK',
    '\t\t\t\ti = i + clen -- JP-HOOK',
    '\t\t\tend -- JP-HOOK',
    '\t\t\tt_insert(wrapTable, line) -- JP-HOOK',
    '\t\t\treturn wrapTable -- JP-HOOK',
    '\t\tend -- JP-HOOK',
])


def patch_text(text):
    if "日本語は文字幅ベース" in text:
        return text, False
    if INSERT_AFTER not in text:
        return text, False
    return text.replace(INSERT_AFTER, INSERT_AFTER + "\n" + BLOCK, 1), True


if __name__ == "__main__":
    import sys
    src = sys.argv[1]
    t = open(src, encoding="utf-8").read()
    out, changed = patch_text(t)
    print("patched" if changed else "no change")
    if changed:
        open(src, "w", encoding="utf-8", newline="\n").write(out)
