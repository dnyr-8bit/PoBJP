#!/usr/bin/env python3
"""gen_patch_manifest.py : GUIインストーラ用パッチマニフェストの生成

patch_*.py の文字列定数 (アンカー/挿入ブロック/旧形式) から
patch_manifest.json を生成する。build/launcher.cs (C# GUI
インストーラ) はこの JSON を読み、「リテラル文字列置換」だけで
インストール/アンインストールを行う。

こうする理由:
  * パッチの繊細な文字列定義を Python 側の一箇所に保つ
    (別言語へ手移植するとエスケープ事故が起きやすい)
  * C# 側は汎用エンジン (find→replace / 逆置換 / バックアップ) のみで、
    ロジックの検証は Python 側のテストで済む

マニフェスト仕様 (エンジンの動作規約):
  patches[].apply[]   : 順に処理。text に replace が既に含まれる→スキップ、
                        find が含まれる→最初の1箇所を置換。
                        どちらも無い→ optional なら無視、必須なら警告
  patches[].unapply[] : アンインストール時に同じ規約で逆置換
  patches[].isPatchedIf : いずれかが含まれれば適用済みとみなす
  ※find/replace は完全リテラル (正規表現ではない)。
  ※アンカーは各対象ファイル内で一意 (テストで検証済み)。
"""
import json
from pathlib import Path

import patch_editcontrol as pe
import patch_sanitise as ps
import patch_updatecheck as pu
import patch_wrapstring as pw

MARKER = "-- JP-HOOK"
INJECT_LINE = f'\tpcall(LoadModule, "JPHook") {MARKER}'
LAUNCH_ANCHOR = "function launch:OnInit()"


def op(find, replace, optional=False):
    d = {"find": find, "replace": replace}
    if optional:
        d["optional"] = True
    return d


def rev(o):
    return {"find": o["replace"], "replace": o["find"],
            **({"optional": True} if o.get("optional") else {})}


def build():
    patches = []

    # Launch.lua: OnInit 冒頭へフック読込1行を挿入
    a = op(LAUNCH_ANCHOR, LAUNCH_ANCHOR + "\n" + INJECT_LINE)
    patches.append({
        "path": "Launch.lua", "required": True,
        "label": "フック読込の注入",
        "isPatchedIf": [INJECT_LINE],
        "apply": [a], "unapply": [rev(a)],
    })

    # UpdateCheck.lua: マーカー行除去→SHA1比較 (偽Update Ready抑制)
    a = op(pu.INSERT_AFTER, pu.INSERT_AFTER + "\n" + pu.BLOCK)
    patches.append({
        "path": "UpdateCheck.lua", "required": False,
        "label": "偽更新通知の抑制",
        "isPatchedIf": ["JP-HOOK-IGNORE"],
        "apply": [a], "unapply": [rev(a)],
    })

    # Modules/Main.lua: 日本語の折り返し
    a = op(pw.INSERT_AFTER, pw.INSERT_AFTER + "\n" + pw.BLOCK)
    patches.append({
        "path": "Modules/Main.lua", "required": False,
        "label": "日本語テキストの折り返し",
        "isPatchedIf": ["日本語は文字幅ベース"],
        "apply": [a], "unapply": [rev(a)],
    })

    # Classes/EditControl.lua: 貼り付け/入力の日本語対応 (挿入型v3)
    # 旧置換形式 (v1/v2) からの自動アップグレード = 先に原文へ戻す
    down = [
        op(pe.GSUB_V2, pe.GSUB_ORIG, optional=True),
        op(pe.GSUB_V1, pe.GSUB_ORIG, optional=True),
        op(pe.FILTER_V2, pe.FILTER_ORIG, optional=True),
    ]
    a1 = op(pe.GSUB_ORIG, pe.GSUB_V3)
    a2 = op(pe.FILTER_ORIG, pe.FILTER_V3)
    patches.append({
        "path": "Classes/EditControl.lua", "required": False,
        "label": "日本語入力/貼り付け対応",
        "isPatchedIf": [pe.GSUB_V3],
        "apply": down + [a1, a2],
        "unapply": [rev(a1), rev(a2)] + down,
    })

    # Modules/Common.lua: sanitiseText の UTF-8 保持 (挿入型v2)
    downc = [op(ps.V1_REPLACE, ps.V1_TARGET, optional=True)]
    a = op(ps.ANCHOR, ps.ANCHOR + "\n" + ps.INSERT)
    patches.append({
        "path": "Modules/Common.lua", "required": False,
        "label": "インポート時のUTF-8保持",
        "isPatchedIf": [ps.INSERT],
        "apply": downc + [a],
        "unapply": [rev(a)] + downc,
    })

    # copyFiles: 配布物に含まれる静的ファイル (インストール時にコピー)。
    # generatedFiles: 配布物に含まれず、setup_assets.py がインストール時に
    #   PoBフォルダへ生成するもの (アンインストール時の削除対象)。
    copy_files = [
        "JPHook.lua",
        "JPHookDict.lua",
        "JPHookUnicode.lua",
        "JPHookFont.lua",
        "JPHookDraw.lua",
        "JPHookUI.lua",
        "JPHookDiagnostics.lua",
        "JPHookUpdate.lua",
        "JPHookPoBUpdate.lua",
        "JPPatchDefs.lua",
        "JPUpdateFormat.lua",
        "JPTranslate.lua",
        "JPReverse.lua",
        "JPDict.lua",
        "JPWords.lua",
    ]
    # アトラスPNGは行高ごとに生成され、構成変更でファイル名が変わり得るため
    # ワイルドカードで掃除する (インストーラ側が展開する)
    generated = ["JPGlyphs.lua", "JPGameDict.lua", "charset.txt",
                 "JPFont.png", "JPFont_*.png"]
    cleanup = [
        "PoBJPDictionary.dat", "PoBJPDictionary.dat.tmp", "PoBJPDictionary.dat.bak",
        "PoBJPDictionary.state", "PoBJPDictionary.state.tmp", "PoBJPDictionary.state.bak",
    ]

    return {
        "version": 2,
        "marker": MARKER,
        "backupSuffix": ".jpbak",
        "copyFiles": copy_files,
        "generatedFiles": generated,
        "cleanupFiles": cleanup,
        "patches": patches,
    }


def lua_string(text):
    """Lua の文字列リテラルへ変換する (ASCII 以外は 3 桁の10進エスケープ)。"""
    out = ['"']
    for byte in text.encode("utf-8"):
        if byte == 0x5C:
            out.append("\\\\")
        elif byte == 0x22:
            out.append('\\"')
        elif byte == 0x0A:
            out.append("\\n")
        elif byte == 0x09:
            out.append("\\t")
        elif 0x20 <= byte < 0x7F:
            out.append(chr(byte))
        else:
            out.append("\\%03d" % byte)
    out.append('"')
    return "".join(out)


def build_lua(manifest):
    """PoB本体更新時の再適用に使う JPPatchDefs.lua の内容を生成する。"""
    lines = [
        "--[[",
        "    PoB本体更新時に再適用する日本語化パッチの定義。",
        "    installer/patches/gen_patch_manifest.py が自動生成する。直接編集しないこと。",
        "]]--",
        "",
        "return {",
        f"    marker = {lua_string(manifest['marker'])},",
        f"    backupSuffix = {lua_string(manifest['backupSuffix'])},",
        "    patches = {",
    ]
    for patch in manifest["patches"]:
        lines += [
            "        {",
            f"            path = {lua_string(patch['path'])},",
            "            apply = {",
        ]
        for operation in patch["apply"]:
            lines += [
                "                {",
                "                    find =",
                f"                        {lua_string(operation['find'])},",
                "                    replace =",
                f"                        {lua_string(operation['replace'])},",
            ]
            if operation.get("optional"):
                lines.append("                    optional = true,")
            lines.append("                },")
        lines += ["            },", "        },"]
    lines += ["    },", "}", ""]
    return "\n".join(lines)


if __name__ == "__main__":
    manifest = build()
    # 出力先は インストーラのフォルダ (patches/ の1つ上)。
    # フラット構成 (exe展開時) では同一フォルダに出す。
    here = Path(__file__).resolve().parent
    out_dir = here.parent if here.name == "patches" else here
    out = out_dir / "patch_manifest.json"
    out.write_text(json.dumps(manifest, ensure_ascii=False, indent=1),
                   encoding="utf-8", newline="\n")
    print(f"wrote {out.name}: {len(manifest['patches'])} patches, "
          f"{len(manifest['copyFiles'])} files")
    runtime_dir = here.parents[1] / "src" / "runtime"
    if here.name == "patches" and runtime_dir.is_dir():
        lua_out = runtime_dir / "JPPatchDefs.lua"
        lua_out.write_text(build_lua(manifest), encoding="utf-8", newline="\n")
        print(f"wrote {lua_out.name}")
