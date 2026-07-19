#!/usr/bin/env python3
r"""Classes/EditControl.lua の 日本語入力対応パッチ (v3: 挿入型)

PoB本体の EditControl には日本語の貼り付けを阻む処理が2箇所ある:

  1. 貼り付け時の text:gsub("[\128-\255]","?")  — 非ASCIIを "?" に置換
  2. 入力フィルタ self.filter = "^%w%p "        — Insert時に非ASCIIを除去

v2 (hook_23〜) は該当行を「置換」していたが、UpdateCheck の整合性回避が
「JP-HOOK マーカー行を削除して SHA1 比較」する方式のため、置換型だと
削除時に原文の行も一緒に消えて整合が取れず、毎回 Update Ready が
出てしまう。v3 では両方を「挿入型」に変更する:

  1. 原文の gsub 行を if/else/end で挟む (原文行そのものは無改変):
         if (main and main.unicode) or _G.JpTranslate then -- JP-HOOK
         else -- JP-HOOK
         text = text:gsub("[\128-\255]","?")   ← 原文のまま
         end -- JP-HOOK
  2. 原文のフィルタ行の直後に上書き行を1行挿入:
         if _G.JpTranslate and self.filter == "^%w%p " then ... end -- JP-HOOK

- 挿入行は全て JP-HOOK マーカー付き → 全除去で原文へ完全復帰 (自己整合)
- フック未導入 (JpTranslate なし) では従来挙動のまま
- v1/v2 の置換型パッチからは自動でアップグレード (原文へ戻してから挿入)
"""
MARKER = "-- JP-HOOK"

# --- 原文の2行 ---
GSUB_ORIG = '\t\t\ttext = text:gsub("[\\128-\\255]","?")'
FILTER_ORIG = '\tself.filter = filter or (main.unicode and "%c" or "^%w%p ")'

# --- v3 挿入 ---
GSUB_V3 = ('\t\t\tif (main and main.unicode) or _G.JpTranslate then ' + MARKER + '\n'
           + '\t\t\telse ' + MARKER + '\n'
           + GSUB_ORIG + '\n'
           + '\t\t\tend ' + MARKER)
FILTER_V3 = (FILTER_ORIG + '\n'
             + '\tif _G.JpTranslate and self.filter == "^%w%p " then self.filter = "%c" end ' + MARKER)

# --- 旧形式 (v1/v2 置換型、アップグレード用) ---
GSUB_V1 = ('\t\t\tif not (main and main.unicode) then '
           'text = text:gsub("[\\128-\\255]","?") end ' + MARKER)
GSUB_V2 = ('\t\t\tif not ((main and main.unicode) or _G.JpTranslate) then '
           'text = text:gsub("[\\128-\\255]","?") end ' + MARKER)
FILTER_V2 = ('\tself.filter = filter or ((main.unicode or _G.JpTranslate) '
             'and "%c" or "^%w%p ") ' + MARKER)


def _downgrade(text):
    """旧置換型を原文へ戻す。"""
    changed = False
    for old in (GSUB_V2, GSUB_V1):
        if old in text:
            text = text.replace(old, GSUB_ORIG)
            changed = True
    if FILTER_V2 in text:
        text = text.replace(FILTER_V2, FILTER_ORIG)
        changed = True
    return text, changed


def patch_text(text):
    text, changed = _downgrade(text)
    if GSUB_V3 not in text and GSUB_ORIG in text:
        text = text.replace(GSUB_ORIG, GSUB_V3, 1)
        changed = True
    if FILTER_V3 not in text and FILTER_ORIG in text:
        text = text.replace(FILTER_ORIG, FILTER_V3, 1)
        changed = True
    return text, changed


def unpatch_text(text):
    text, changed = _downgrade(text)
    if GSUB_V3 in text:
        text = text.replace(GSUB_V3, GSUB_ORIG)
        changed = True
    if FILTER_V3 in text:
        text = text.replace(FILTER_V3, FILTER_ORIG)
        changed = True
    return text, changed


def is_patched(text):
    return GSUB_V3 in text and FILTER_V3 in text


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
