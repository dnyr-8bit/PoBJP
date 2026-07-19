#!/usr/bin/env python3
"""build_exe.py : 配布用の単一ファイル Setup.exe をビルドする

利用者に渡すのは Setup.exe 1つだけ。app一式 (Install-JP.ps1 / 翻訳データ /
生成スクリプト) を app.zip にまとめ、exeのリソースへ埋め込む。
実行時は %TEMP% に展開して動き、終了時に自分で消える
(→ 利用者のフォルダには何も残らない)。

ビルド: リポジトリルートの BuildExe.bat をダブルクリック
        (または python build/build_exe.py)
出力:   ルートに PoB-JP.exe
  もしくは手動で:
    csc /target:winexe /win32icon:setup_icon.ico ^
        /reference:System.Windows.Forms.dll ^
        /resource:app.zip,app.zip /out:Setup.exe launcher.cs
"""
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent      # build/
ROOT = HERE.parent                          # リポジトリルート

# 配布する実行ファイル名。
# ★"Setup" / "Install" / "Update" を名前に含めないこと。
#   Windows のプログラム互換性アシスタント (PCA) はこれらの語を含む exe を
#   「インストーラ」と推測し、昇格もレジストリ登録もせず終了すると
#   「このプログラムは正しくインストールされなかった可能性があります」
#   という誤警告を出す (インストーラ検出ヒューリスティック)。
OUT_NAME = "PoB-JP.exe"

# exe に埋め込むファイル (これだけで動く一式)
# ビルドに必要な補助ファイル (exeには埋め込まないがコンパイル時に使う)
#   launcher.cs   : ランチャー本体
#   setup_icon.ico: アイコン
#   app.manifest  : PCA誤検知の抑止 + DPI対応の宣言
# exe に埋め込むファイル (リポジトリ内の実パス)。
# ★ zip の中はフラット (階層なし) にする。exe は %TEMP% にフラット展開し、
#   Install-JP.ps1 はそこから全ファイルを見つける前提で動く。
EMBED = [
    ROOT / "installer" / "Install-JP.ps1",      # GUIインストーラ本体
    ROOT / "installer" / "patch_manifest.json",  # パッチ定義
    HERE / "setup_icon.ico",                     # GUI/タスクバー用アイコン
    ROOT / "src" / "runtime" / "JPHook.lua",                # エントリポイント
    ROOT / "src" / "runtime" / "JPHookDict.lua",            # 辞書ロード
    ROOT / "src" / "runtime" / "JPHookUnicode.lua",         # Unicode初期化
    ROOT / "src" / "runtime" / "JPHookFont.lua",            # フォント管理
    ROOT / "src" / "runtime" / "JPHookDraw.lua",            # 描画フック
    ROOT / "src" / "runtime" / "JPHookUI.lua",              # 設定UI
    ROOT / "src" / "runtime" / "JPHookDiagnostics.lua",     # 診断
    ROOT / "src" / "runtime" / "JPTranslate.lua",           # 翻訳パイプライン
    ROOT / "src" / "runtime" / "JPReverse.lua",             # アイテム逆変換
    ROOT / "src" / "dictionaries" / "JPDict.lua",           # UI辞書
    ROOT / "src" / "dictionaries" / "JPWords.lua",          # レア名語彙
    ROOT / "src" / "assets" / "charset.txt",                 # アトラス用文字セット
    ROOT / "tools" / "setup_assets.py",         # アセット生成の司令塔
    ROOT / "tools" / "gen_atlas.py",            # フォントアトラス生成
    ROOT / "tools" / "gen_gamedict.py",         # ゲーム辞書生成
]


def find_compiler():
    """C#コンパイラを探す (Windows: csc / Linux: mcs)。"""
    for name in ("csc", "mcs"):
        p = shutil.which(name)
        if p:
            return p
    # Windows: .NET Framework 同梱の csc (追加インストール不要)
    # Framework64 → Framework の順に、新しいバージョンから探す
    for root in (r"C:\Windows\Microsoft.NET\Framework64",
                 r"C:\Windows\Microsoft.NET\Framework"):
        base = Path(root)
        if not base.is_dir():
            continue
        for ver in sorted(base.glob("v4*"), reverse=True):
            csc = ver / "csc.exe"
            if csc.is_file():
                return str(csc)
    sys.exit("エラー: C#コンパイラ (csc / mcs) が見つかりません。\n"
             "  Windows: Developer Command Prompt for VS から実行するか、\n"
             "           C:\\Windows\\Microsoft.NET\\Framework64\\v4.0.30319\\csc.exe を使ってください\n"
             "  Linux:   apt install mono-mcs")


def main():
    missing = [str(f) for f in EMBED if not f.is_file()]
    if missing:
        sys.exit(f"エラー: 埋め込み対象が見つかりません: {', '.join(missing)}")

    # 1. app.zip を作る (deflate。ランチャー側の自前展開が対応する形式)
    #    arcname はファイル名のみ = zip内はフラット
    zip_path = HERE / "app.zip"
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for f in EMBED:
            z.write(f, arcname=f.name)
    print(f"app.zip: {len(EMBED)} ファイル, {zip_path.stat().st_size:,} bytes")

    # 2. exe をビルド
    cc = find_compiler()
    icon = HERE / "setup_icon.ico"
    manifest = HERE / "app.manifest"
    cmd = [cc, "-target:winexe", "-r:System.Windows.Forms.dll",
           f"-resource:{zip_path},app.zip", f"-out:{ROOT / OUT_NAME}",
           str(HERE / "launcher.cs")]
    if icon.is_file():
        cmd.insert(2, f"-win32icon:{icon}")

    # アプリケーションマニフェスト (PCA誤検知の抑止 + DPI宣言)。
    # Windows の csc は -win32manifest に対応するが、Mono の mcs は非対応
    # (指定しても黙って無視される) ため、コンパイラを見て切り替える。
    is_csc = Path(cc).stem.lower() == "csc"
    if manifest.is_file() and is_csc:
        cmd.insert(2, f"-win32manifest:{manifest}")
    r = subprocess.run(cmd, cwd=str(HERE), capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout + r.stderr)
        sys.exit("ビルドに失敗しました")

    zip_path.unlink()  # 中間ファイルは残さない
    exe = ROOT / OUT_NAME

    if not is_csc:
        print("注: Mono の mcs はマニフェストを埋め込めません。")
        print("    Windows の csc (BuildExe.bat) でビルドすると "
              "app.manifest も埋め込まれ、PCA誤検知への備えが二重になります。")


if __name__ == "__main__":
    main()
