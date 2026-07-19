#!/usr/bin/env python3
r"""UpdateCheck.lua 最小パッチ (v3: 軽量・対象限定)

元コードの整合チェックは:
    elseif localFiles[name] then
        local file = io.open(localFiles[name].fullPath, "rb")
        ...
        local content = file:read("*a")
        file:close()
        if data.sha1 ~= sha1(content) and ... then  -- ここで注入ファイルが落ちる

このパッチは content 読み込みの直後に1ブロックだけ挿入し、
「content に JP-HOOK 注入行が含まれる場合に限り、それを除去した版で
content を上書き」する。除去後が公式と一致すれば後続の sha1 比較を通る。

- 追加のファイルI/O・一時ファイルは一切なし (既に読んだ content を加工するだけ)
- 注入行を含まない通常ファイルは content が変わらず、挙動は完全に元のまま
- 本物の更新 (注入除去後も公式と異なる) は後続 if がそのまま検知
- 挿入行は全て JP-HOOK マーカー付き → 全除去で原文へ完全復帰 (自己整合)
"""
MARKER = "-- JP-HOOK"

# content 読み込み直後、整合 if の直前 (一意に決まる)
INSERT_AFTER = "\t\t\tlocal content = file:read(\"*a\")\n\t\t\tfile:close()"

BLOCK = "\n".join([
    '\t\t\tif content:find("-- JP-HOOK", 1, true) then -- JP-HOOK',
    '\t\t\t\tcontent = content:gsub("[^\\n]*"..("%-%- JP%-HOOK").."[^\\n]*\\n?", "") -- JP-HOOK-IGNORE',
    '\t\t\tend -- JP-HOOK',
])


def patch_text(text):
    if "JP-HOOK-IGNORE" in text:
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
