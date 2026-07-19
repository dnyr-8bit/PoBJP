#!/usr/bin/env python3
"""install_jp.py : pob-jp-hook インストーラ (開発者向け・マニフェスト駆動)

使い方:
    python install_jp.py <PoBのインストールフォルダ>              # 適用/更新
    python install_jp.py <PoBのインストールフォルダ> --uninstall  # 完全解除
(通常の利用者は Setup.exe / Install-JP.ps1 を使う。これは開発・検証用の
 同等CLI。ApplyTranslate.bat / UninstallTranslate.bat から呼ばれる)

設計 (v2.53〜):
  パッチ適用のロジックは patch_manifest.json を読む「リテラル文字列
  置換エンジン」だけで、Install-JP.ps1 の Apply-Ops と同一セマンティクス。
  以前はこのファイルが patch_*.py を直接呼ぶ独自実装を持っていたが、
  エンジンの二重実装 (PS版とPython版の3箇所同期) を解消するため
  マニフェスト駆動に一本化した。

  パッチの中身を変えたいとき:
    1. 該当の patch_*.py の文字列定数を編集
    2. python gen_patch_manifest.py で patch_manifest.json を再生成
    3. このスクリプト/PSインストーラは再生成された定義をそのまま使う
  (patch_*.py は「マニフェストの生成材料」であり、実行時には読まれない)

エンジン規約 (Install-JP.ps1 と同一。ARCHITECTURE.md §2 参照):
  * 1オペレーション = find → replace のリテラル置換 (正規表現ではない)
  * replace が find より長い (挿入系):
      replace が本文にあれば適用済み→スキップ /
      find があれば最初の1箇所を置換 /
      どちらも無ければ optional なら無視、必須なら警告
  * replace が短い (除去系・逆置換・旧形式ダウングレード):
      find を先に判定 (replace は本文に常在し得るため)
  * 読み込み時に CRLF→LF を正規化し、LF で書き戻す
    (PoB の UpdateCheck は LF/CRLF 両方の SHA1 で照合するため安全)
"""
import argparse
import json
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


# ---------- ファイル探索 ----------
# このプロジェクトは2つのレイアウトで動く:
#   (a) 開発リポジトリ  … src/runtime, dictionaries, assets に分かれている
#   (b) 配布exeの実行時 … app.zip が %TEMP% にフラット展開される
# どちらでも同じコードが動くよう、既知の候補ディレクトリから探す。
_SEARCH_DIRS = [
    HERE,                       # フラット展開 (exe実行時) / 同一フォルダ
    HERE.parent / "src" / "runtime",       # 実行コード
    HERE.parent / "src" / "dictionaries",  # 辞書データ
    HERE.parent / "src" / "assets",        # 文字セット
    HERE.parent / "tools",      # 生成スクリプト (gen_atlas.py 等)
    HERE.parent / "installer",  # patch_manifest.json 等
    HERE.parent,                # リポジトリルート
]


def find_file(name: str):
    """名前からファイルの実パスを解決する。見つからなければ None。"""
    for d in _SEARCH_DIRS:
        p = d / name
        if p.is_file():
            return p
    return None



# ---------- マニフェスト ----------

def load_manifest() -> dict:
    """patch_manifest.json を読む。無ければ gen_patch_manifest から生成を試みる。"""
    mf = find_file("patch_manifest.json")
    if mf:
        return json.loads(mf.read_text(encoding="utf-8"))
    try:
        sys.path.insert(0, str(HERE / "patches"))
        import gen_patch_manifest
        print("patch_manifest.json が無いため生成材料から構築します")
        return gen_patch_manifest.build()
    except Exception as e:
        sys.exit(f"エラー: patch_manifest.json がありません ({e})\n"
                 "       python gen_patch_manifest.py で生成してください")


# ---------- 置換エンジン (Install-JP.ps1 の Apply-Ops と同一規約) ----------

def read_utf8(path: Path) -> str:
    """UTF-8で読み、改行を LF に正規化して返す (実環境の PoB は CRLF のことがある)。"""
    return path.read_text(encoding="utf-8").replace("\r\n", "\n")


def write_utf8(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8", newline="\n")


def apply_ops(text: str, ops: list) -> tuple:
    """オペレーション列を順に適用。(新テキスト, 警告リスト) を返す。"""
    warnings = []
    for o in ops:
        find, replace = o["find"], o["replace"]
        if len(replace) >= len(find):
            # 挿入系: 適用済み判定 (replaceの存在) を先に
            if replace in text:
                continue
            if find in text:
                text = text.replace(find, replace, 1)
            elif not o.get("optional"):
                warnings.append(find[:40])
        else:
            # 除去系: find の存在を先に判定 (replaceは本文に常在し得る)
            if find in text:
                text = text.replace(find, replace, 1)
            elif replace in text:
                continue
            elif not o.get("optional"):
                warnings.append(find[:40])
    return text, warnings


# ---------- インストール / アンインストール ----------

def resolve_base(target: Path) -> Path:
    """PoBフォルダを特定 (直下 or src/ に Launch.lua)。"""
    if (target / "Launch.lua").is_file():
        return target
    if (target / "src" / "Launch.lua").is_file():
        return target / "src"
    sys.exit(f"エラー: {target} に Launch.lua が見つかりません。")


def install(target: Path) -> None:
    manifest = load_manifest()
    base = resolve_base(target)
    bak = manifest["backupSuffix"]

    # 1. パッチ適用
    for p in manifest["patches"]:
        path = base / p["path"]
        if not path.is_file():
            if p.get("required"):
                sys.exit(f"エラー: {p['path']} が見つかりません。")
            print(f"警告: {p['path']} が見つからないためスキップ")
            continue
        text = read_utf8(path)
        already = any(m in text for m in p.get("isPatchedIf", []))
        new_text, warnings = apply_ops(text, p["apply"])
        if new_text != text:
            bak_path = Path(str(path) + bak)
            # 公式アップデート後は旧版の .jpbak が残っていても、
            # 現在の未パッチ原文をバックアップし直す。
            if not already:
                shutil.copy2(path, bak_path)
            write_utf8(path, new_text)
            print(f"{p['path']}: {p.get('label', 'パッチ')} を適用")
        elif already:
            print(f"{p['path']}: 適用済み (スキップ)")
        if warnings:
            print(f"警告: {p['path']} のアンカーが見つかりません (PoBバージョン差異?)")
            print(f"      → 該当 patch_*.py の定数を更新し gen_patch_manifest.py を再実行")

    # 2. 静的ファイルのコピー
    copied = 0
    for name in manifest["copyFiles"]:
        src = find_file(name)
        if src:
            shutil.copy2(src, base / name)
            copied += 1
        else:
            print(f"警告: {name} がコピー元にありません")
    print(f"コピー: {copied} ファイル")

    # 3. 生成アセットの案内 (生成自体は setup_assets.py / GUIインストーラの仕事)
    missing = [n for n in ("JPGlyphs.lua", "JPGameDict.lua")
               if not (base / n).is_file()]
    if missing:
        print("案内: " + ", ".join(missing) + " が未生成です。")
        print(f"      python tools/setup_assets.py --pob \"{base}\" で自動生成できます")
        print("      (Setup.exe のGUIインストーラなら全て自動で行われます)")

    print("\n完了。PoBを起動してください。")
    print("本物のアップデートは通常どおり通知されます。更新後は本スクリプトを再実行してください。")


def uninstall(target: Path) -> None:
    manifest = load_manifest()
    base = resolve_base(target)
    bak = manifest["backupSuffix"]

    # 1. パッチ解除: バックアップ復元を優先、無ければ逆置換
    for p in manifest["patches"]:
        path = base / p["path"]
        bak_path = Path(str(path) + bak)
        if bak_path.is_file():
            shutil.copy2(bak_path, path)
            bak_path.unlink()
            print(f"{p['path']}: バックアップから復元")
        elif path.is_file():
            text = read_utf8(path)
            new_text, _ = apply_ops(text, p["unapply"])
            if new_text != text:
                write_utf8(path, new_text)
                print(f"{p['path']}: 逆置換で復元")

    # 2. コピー物と生成物の削除
    removed = 0
    for name in manifest["copyFiles"] + manifest.get("generatedFiles", []):
        # generatedFiles にはワイルドカード (JPFont_*.png) が含まれ得る
        targets = sorted(base.glob(name)) if "*" in name else [base / name]
        for f in targets:
            if f.is_file():
                f.unlink()
                removed += 1
    print(f"削除: {removed} ファイル")
    print("\nアンインストール完了。")


def main() -> None:
    ap = argparse.ArgumentParser(description="pob-jp-hook installer (dev CLI)")
    ap.add_argument("target", help="PoBのインストールフォルダ")
    ap.add_argument("--uninstall", action="store_true", help="日本語化を完全解除")
    args = ap.parse_args()
    target = Path(args.target)
    if args.uninstall:
        uninstall(target)
    else:
        install(target)


if __name__ == "__main__":
    main()
