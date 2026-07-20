#!/usr/bin/env python3
"""setup_assets.py : 開発環境で生成アセットを作成する補助ツール

以下の素材を取得・生成する。公式リリースでは build_release_assets.py が
ビルド時にこの機能を利用し、生成済みファイルだけを PoB-JP.exe に埋め込む。
利用者PCではPython/Pillowを使用せず、ネットワーク取得も行わない。

  1. フォント (BIZ UDPGothic, OFL)  … GitHub (google/fonts) からDL
  2. グリフアトラス JPFont_*.png + JPGlyphs.lua … gen_atlas.py で生成
  3. ゲームデータ辞書 JPGameDict.lua … 公式トレードAPI/RePoEから
     gen_gamedict.py --fetch で生成

開発者向けの使い方:
    python setup_assets.py --pob "C:\\Path of Building Community"

オプション:
    --force        既存の生成物があっても作り直す
    --skip-gamedict  ゲームデータ辞書の生成を飛ばす (オフライン時など)
    --cache DIR    フォント等の一時DL先 (既定: OSの一時フォルダ配下)

終了コード: 0=完了 / 2=アトラスは生成できたがゲーム辞書は失敗 (部分成功。
  日本語UIは動くがアイテム名/Mod文が英語のまま。再実行で回復可) / 1=失敗
"""
import argparse
import hashlib
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent


# ---------- ファイル探索 ----------
# 開発リポジトリ内の既知の候補ディレクトリから探す。
_SEARCH_DIRS = [
    HERE,                       # 同一フォルダ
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


# フォントの取得元 (google/fonts リポジトリ、SIL Open Font License)
FONT_COMMIT = "7da950f21232dc96d330070ae4cd5b98f02026d3"
FONT_SOURCES = {
    "BIZUDPGothic-Bold.ttf": {
        "url": f"https://raw.githubusercontent.com/google/fonts/{FONT_COMMIT}/ofl/bizudpgothic/BIZUDPGothic-Bold.ttf",
        "sha256": "30eba52fc837e8b62c97d4b82e6706583149fb7294e3712dd71a655eaea80a90",
    },
    "BIZUDPGothic-Regular.ttf": {
        "url": f"https://raw.githubusercontent.com/google/fonts/{FONT_COMMIT}/ofl/bizudpgothic/BIZUDPGothic-Regular.ttf",
        "sha256": "258d7156c165f2ff774b6efee637c22c3b950de0d8a10e501137061bc8085d01",
    },
}
# アトラスのフェイス構成。
# PoB が DrawString に渡す height は 12/14/16/18/20/22/24 (と大見出しの52)。
# 行高(unitH)をこれらに一致させたフェイスを焼くと拡縮率 1.0 の等倍描画になり、
# 小さな漢字が滲まない (不一致だと 16px 要求→17px を 0.94 倍縮小、など)。
ATLAS_LINE_HEIGHTS = "12,14,16,18,20,22,24"
ATLAS_SIZES = "40"   # 大見出し用の予備フェイス (unitH 48)
SMALL_MAX = "15"     # このフォントサイズ以下は Regular ウェイト (小サイズの可読性)

# 生成物 (PoBフォルダに置かれる)
ATLAS_OUTPUTS = ["JPGlyphs.lua", "JPFont.png"] + [
    f"JPFont_{h}.png" for h in ATLAS_LINE_HEIGHTS.split(",")
]
GAMEDICT_OUTPUT = "JPGameDict.lua"
GAMEDICT_SCHEMA_MARKER = "-- スキーマ: 2 (パッシブノードフレーバー)"


def log(msg):
    """ビルド/開発者CLI向けの進捗行。"""
    print(msg, flush=True)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(url, dest: Path, expected_sha256: str):
    if not url.lower().startswith("https://"):
        raise ValueError(f"HTTPS以外の取得元は拒否しました: {url}")
    log(f"  ダウンロード: {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "pob-jp-hook-setup"})
    tmp = tempfile.NamedTemporaryFile(
        prefix=dest.name + ".", suffix=".download", dir=dest.parent, delete=False)
    tmp_path = Path(tmp.name)
    try:
        with tmp, urllib.request.urlopen(req, timeout=120) as r:
            shutil.copyfileobj(r, tmp)
        actual = sha256_file(tmp_path)
        if actual.lower() != expected_sha256.lower():
            raise ValueError(
                f"SHA-256検証失敗: {dest.name} "
                f"期待={expected_sha256} 実際={actual}")
        tmp_path.replace(dest)
    finally:
        tmp_path.unlink(missing_ok=True)
    log("  SHA-256: 検証済み")
    log(f"  → {dest.name} ({dest.stat().st_size:,} bytes)")


def ensure_fonts(cache: Path, force: bool) -> dict:
    """フォント2書体を取得。戻り値は {ファイル名: パス}。"""
    cache.mkdir(parents=True, exist_ok=True)
    paths = {}
    for name, source in FONT_SOURCES.items():
        dest = cache / name
        valid_cache = dest.exists() and sha256_file(dest) == source["sha256"]
        if force or not valid_cache:
            download(source["url"], dest, source["sha256"])
        else:
            log(f"  フォント再利用: {name} (SHA-256検証済み)")
        paths[name] = dest
    return paths


def build_atlas(pob: Path, fonts: dict, force: bool) -> bool:
    """gen_atlas.py でアトラス+メトリクスを PoB フォルダへ生成。"""
    if not force and all((pob / f).exists() for f in ATLAS_OUTPUTS):
        log("アトラス: 生成済み (スキップ。作り直すには --force)")
        return True
    log("アトラス生成中 (9,000文字 x 8サイズ、2〜4分かかります)...")
    # gen_gamedict も out.parent の charset.txt / JPGlyphs.lua を参照するため、
    # charset を PoB 側にも置いておく (削除は uninstall 時にまとめて行う)
    shutil.copy2(find_file("charset.txt"), pob / "charset.txt")
    cmd = [sys.executable, str(find_file("gen_atlas.py")), str(find_file("charset.txt")),
           str(fonts["BIZUDPGothic-Bold.ttf"]), str(pob),
           "--line-heights", ATLAS_LINE_HEIGHTS,
           "--sizes", ATLAS_SIZES,
           "--small-font", str(fonts["BIZUDPGothic-Regular.ttf"]),
           "--small-max", SMALL_MAX]
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8")
    for line in (r.stdout or "").splitlines():
        log("  " + line)
    if r.returncode != 0:
        log("  アトラス生成に失敗:")
        for line in (r.stderr or "").splitlines()[-5:]:
            log("  " + line)
        return False
    return True


def build_gamedict(pob: Path, force: bool) -> bool:
    """gen_gamedict.py --fetch でゲームデータ辞書を生成し PoB へ配置。"""
    current = pob / GAMEDICT_OUTPUT
    if not force and current.exists():
        try:
            if GAMEDICT_SCHEMA_MARKER in current.read_text(encoding="utf-8", errors="ignore")[:512]:
                log("ゲームデータ辞書: 生成済み (スキップ)")
                return True
            log("ゲームデータ辞書: 旧形式のため再生成")
        except OSError:
            pass
    log("ゲームデータ辞書を生成中 (公式トレードAPI/RePoEから取得)...")
    # gen_gamedict.py は cwd に出力するため、一時作業ディレクトリで実行して
    # 成果物だけ PoB へ配置する (配布フォルダには何も残さない)
    # --out で PoB フォルダへ直接出力する (配布フォルダには何も書かない)。
    # gen_gamedict は out.parent を作業基準にするため、charset.txt / JPGlyphs.lua も
    # PoB 側を参照する。charset は事前にコピー済み (build_atlas が配置)。
    out = pob / GAMEDICT_OUTPUT
    r = subprocess.run([sys.executable, str(find_file("gen_gamedict.py")),
                        "--fetch", "--out", str(out)],
                       capture_output=True, text=True, encoding="utf-8")
    for line in (r.stdout or "").splitlines()[-8:]:
        log("  " + line)
    if r.returncode != 0 or not out.exists():
        log("  ゲームデータ辞書の生成に失敗 (ネットワーク/API制限の可能性)")
        for line in (r.stderr or "").splitlines()[-5:]:
            log("  " + line)
        return False
    log(f"  → {GAMEDICT_OUTPUT} を配置")
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pob", required=True, help="PoBのインストールフォルダ")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--skip-gamedict", action="store_true")
    ap.add_argument("--cache",
                    default=str(Path(tempfile.gettempdir()) / "pob-jp-hook-cache"),
                    help="フォント等の一時DL先")
    args = ap.parse_args()

    pob = Path(args.pob)
    if not (pob / "Launch.lua").exists():
        log(f"エラー: {pob} に Launch.lua がありません")
        return 1

    log("=== アセットの自動セットアップ ===")
    try:
        fonts = ensure_fonts(Path(args.cache), args.force)
    except Exception as e:
        log(f"フォントの取得に失敗: {e}")
        log("(ネットワーク接続を確認して再実行してください)")
        return 1

    if not build_atlas(pob, fonts, args.force):
        return 1

    ok_dict = True
    if args.skip_gamedict:
        log("ゲームデータ辞書: スキップ指定")
    else:
        ok_dict = build_gamedict(pob, args.force)

    if ok_dict:
        log("=== アセットセットアップ完了 ===")
        return 0
    log("=== 部分完了: UI翻訳は動作 / アイテム名・Mod文は後で再実行 ===")
    return 2


if __name__ == "__main__":
    sys.exit(main())
