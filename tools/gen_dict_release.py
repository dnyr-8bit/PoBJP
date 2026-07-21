#!/usr/bin/env python3
"""辞書更新パッケージのリリースアセットを生成する。

出力 (GitHub Releases へそのままアップロードする2ファイル):
  - jpdict_update.dat  : タブ区切りの辞書データ (Luaコードではない)
  - jpdict_version.txt : バージョン / sha256 / サイズ / 必要フック版

PoBはLuaJITで動作するため、書き出しと往復検証は必ずLuaJITで行う
(tools/dump_dict.lua)。lua5.1では通ってしまう差異があるため代用しない。
"""
import argparse
import datetime
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
DATA_NAME = "pobjp_dictionary_v2.dat"
VERSION_NAME = "pobjp_dictionary_version.txt"
# 辞書データの形式を解釈できる最低フックバージョン。
MIN_HOOK = "1.2.0"


def find_luajit() -> str:
    """LuaJIT実行ファイルを探す。見つからなければ終了する。"""
    candidate = shutil.which("luajit")
    if candidate:
        return candidate
    local = Path(os.environ.get("LOCALAPPDATA", "")) / "Programs" / "LuaJIT" / "bin" / "luajit.exe"
    if local.is_file():
        return str(local)
    raise SystemExit(
        "LuaJIT が見つかりません。PoBと同じLuaJIT 2.1で検証する必要があります。"
    )


def exe_version() -> str:
    """build/launcher.cs の AssemblyFileVersion から本体バージョンを読み取る。"""
    source = (ROOT / "build" / "launcher.cs").read_text(encoding="utf-8")
    import re
    found = re.search(r'AssemblyFileVersion\("(\d+)\.(\d+)\.(\d+)\.', source)
    if not found:
        raise SystemExit("launcher.cs から AssemblyFileVersion を読み取れません")
    return f"{found.group(1)}.{found.group(2)}.{found.group(3)}"


def default_version() -> str:
    """UTC日付ベースの既定バージョン文字列を返す。"""
    today = datetime.datetime.now(datetime.timezone.utc)
    return today.strftime("%Y.%m.%d")


def check_charset(data_path: Path, strict: bool) -> None:
    """パッケージ内の非ASCII文字がフォントアトラスに焼かれているか確認する。

    charset.txt に無い文字は実行時に豆腐 (欠落グリフ) 表示となるため、
    リリース前にここで検出する。
    """
    charset = set((ROOT / "src" / "assets" / "charset.txt").read_text(encoding="utf-8"))
    used: set[str] = set()
    for line in data_path.read_text(encoding="utf-8").splitlines():
        if line.startswith(("#", "[")):
            continue
        # 値フィールド (タブの右側) だけを対象にする。キーは英語原文。
        _, _, value = line.partition("\t")
        used.update(ch for ch in value if ord(ch) > 0x7F)
    missing = sorted(used - charset)
    if missing:
        preview = "".join(missing[:40])
        message = (
            f"charset.txt に無い文字が {len(missing)} 個あります: {preview}\n"
            "  → src/assets/charset.txt へ追記し、アトラスを再生成してください。"
        )
        if strict:
            raise SystemExit(message)
        print("警告: " + message)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "release_update")
    parser.add_argument("--version", default=None,
                        help="辞書バージョン (既定: UTC日付 YYYY.MM.DD)")
    parser.add_argument("--rev", type=int, default=None,
                        help="同日内の再リリース番号 (バージョン末尾へ付与)")
    parser.add_argument("--strict-charset", action="store_true",
                        help="charset.txt に無い文字があればエラーにする")
    parser.add_argument("--exe-version", default=None,
                        help="公開中の本体exeバージョン (既定: launcher.cs から自動取得)")
    parser.add_argument("--game-dict", type=Path, required=True,
                        help="今回公開するJPGameDict.lua")
    args = parser.parse_args()

    version = args.version or default_version()
    if args.rev is not None:
        version = f"{version}.{args.rev}"

    out_dir = args.out.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    data_path = out_dir / DATA_NAME
    game_dict = args.game_dict.resolve()
    if not game_dict.is_file() or game_dict.stat().st_size < 100_000:
        raise SystemExit(f"JPGameDict.lua が見つからないか小さすぎます: {game_dict}")

    luajit = find_luajit()
    result = subprocess.run(
        [luajit, str(HERE / "dump_dict.lua"), str(ROOT), version,
         str(data_path), str(game_dict)],
        text=True, encoding="utf-8", errors="replace",
    )
    if result.returncode != 0:
        raise SystemExit("辞書パッケージの生成に失敗しました")

    check_charset(data_path, args.strict_charset)

    payload = data_path.read_bytes()
    if len(payload) > 16 * 1024 * 1024:
        raise SystemExit(f"更新パッケージが上限を超えました: {len(payload)} bytes")
    digest = hashlib.sha256(payload).hexdigest()
    exever = args.exe_version or exe_version()
    version_text = "".join([
        "#POBJP-VER 1\n",
        f"data={DATA_NAME}\n",
        f"exever={exever}\n",
        f"minhook={MIN_HOOK}\n",
        f"sha256={digest}\n",
        f"size={len(payload)}\n",
        f"version={version}\n",
    ])
    (out_dir / VERSION_NAME).write_text(version_text, encoding="utf-8", newline="\n")

    print(f"sha256: {digest}")
    print(f"リリースアセット生成: OK → {out_dir}")
    print(f"  {DATA_NAME} と {VERSION_NAME} を GitHub Releases へアップロードしてください。")


if __name__ == "__main__":
    main()
