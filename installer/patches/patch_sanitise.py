#!/usr/bin/env python3
r"""Modules/Common.lua の sanitiseText UTF-8保持パッチ (v2: 挿入型)

sanitiseText() は非ASCIIを "?" 化する第2のポイント (ItemsTab の
pasteFilter / Item:ParseRaw / ImportTab 等から呼ばれる)。

v1 (hook_24) は末尾 gsub の置換文字列だけを差し替えていたが、2つ問題:
  1. UpdateCheck の整合性回避 (マーカー行削除→SHA1比較) は置換型を
     復元できず、毎回 Update Ready が出る
  2. 置換型では手前の1バイト置換 (\150 \151 \228 \246 → "-"/"a"/"o":
     Windows-1252 対策) が日本語にも走る。これらのバイトは UTF-8 の
     多バイト文字の一部に頻出し (例: 「中」= E4 B8 AD の E4=\228)、
     該当漢字を含むレア名等が破壊される潜在バグだった

v2 はフック存在時の早期リターンを1行「挿入」する:
  - <> タグ除去と多バイトのダッシュ/ウムラウト正規化 (UTF-8的に安全な
    3バイト/2バイト完全一致) のみ適用し、1バイト置換と "?" 化はスキップ
  - フック未導入では従来挙動のまま
  - 挿入行はマーカー付き → 全除去で原文へ完全復帰 (自己整合)
"""
MARKER = "-- JP-HOOK"

ANCHOR = 'function sanitiseText(text)\n\tif not text then return nil end'

INSERT = ('\tif text and _G.JpTranslate and text:find("[\\128-\\255<]") then '
          'return (text:gsub("%b<>", "")'
          ':gsub("\\226\\128\\144", "-"):gsub("\\226\\128\\145", "-")'
          ':gsub("\\226\\128\\146", "-"):gsub("\\226\\128\\147", "-")'
          ':gsub("\\226\\128\\148", "-"):gsub("\\226\\128\\149", "-")'
          ':gsub("\\226\\136\\146", "-")'
          ':gsub("\\195\\164", "a"):gsub("\\195\\182", "o")) end ' + MARKER)

# v1 (hook_24/25) の置換形式 (アップグレード用)
V1_TARGET = '\t\t:gsub("[\\128-\\255]", "?")'
V1_REPLACE = '\t\t:gsub("[\\128-\\255]", _G.JpTranslate and "%0" or "?") ' + MARKER


def _downgrade(text):
    if V1_REPLACE in text:
        return text.replace(V1_REPLACE, V1_TARGET), True
    return text, False


def patch_text(text):
    text, changed = _downgrade(text)
    if INSERT in text:
        return text, changed
    if ANCHOR not in text:
        return text, changed
    text = text.replace(ANCHOR, ANCHOR + "\n" + INSERT, 1)
    return text, True


def unpatch_text(text):
    text, changed = _downgrade(text)
    if INSERT in text:
        text = text.replace("\n" + INSERT, "", 1)
        changed = True
    return text, changed


def is_patched(text):
    return INSERT in text


if __name__ == "__main__":
    import sys
    src = sys.argv[1]
    t = open(src, encoding="utf-8").read()
    patched, changed = patch_text(t)
    if changed:
        open(src, "w", encoding="utf-8", newline="\n").write(patched)
        print("patched")
    else:
        print("no change")
