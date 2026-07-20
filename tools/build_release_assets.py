#!/usr/bin/env python3
"""リリースEXEに同梱するアセットをビルド時に生成する。

このスクリプトは開発/リリース環境でのみ実行される。
利用者向け PoB-JP.exe に Python/Pillow/フォント本体は含めず、
生成済みの辞書・グリフデータ・PNGだけを同梱する。
"""
import argparse
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))

from setup_assets import (  # noqa: E402
    ATLAS_LINE_HEIGHTS,
    ATLAS_OUTPUTS,
    ATLAS_SIZES,
    GAMEDICT_OUTPUT,
    GAMEDICT_SCHEMA_MARKER,
    SMALL_MAX,
    ensure_fonts,
)


def run_checked(cmd: list[str]) -> None:
    print("+", " ".join(str(x) for x in cmd), flush=True)
    result = subprocess.run(cmd, text=True, encoding="utf-8", errors="replace")
    if result.returncode != 0:
        raise SystemExit(f"アセット生成コマンドが失敗しました: {result.returncode}")


def verify_outputs(out_dir: Path) -> None:
    expected = [GAMEDICT_OUTPUT, "charset.txt", *ATLAS_OUTPUTS]
    missing = [name for name in expected if not (out_dir / name).is_file()]
    if missing:
        raise SystemExit("生成物が不足しています: " + ", ".join(missing))
    if (out_dir / GAMEDICT_OUTPUT).stat().st_size < 100_000:
        raise SystemExit("JPGameDict.lua が小さすぎます")
    head = (out_dir / GAMEDICT_OUTPUT).read_text(encoding="utf-8", errors="ignore")[:512]
    if GAMEDICT_SCHEMA_MARKER not in head:
        raise SystemExit("JPGameDict.lua のスキーマが予期した形式ではありません")
    for name in ATLAS_OUTPUTS:
        if (out_dir / name).stat().st_size == 0:
            raise SystemExit(f"生成物が空です: {name}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()

    out_dir = args.out.resolve()
    cache_dir = args.cache.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    cache_dir.mkdir(parents=True, exist_ok=True)

    # 辞書生成を先に行い、新出文字を charset.txt へ反映してから
    # アトラスを焼く。この順序で辞書内の文字欠落を防ぐ。
    shutil.copy2(ROOT / "src" / "assets" / "charset.txt", out_dir / "charset.txt")
    run_checked([
        sys.executable,
        str(HERE / "gen_gamedict.py"),
        "--fetch",
        "--out",
        str(out_dir / GAMEDICT_OUTPUT),
    ])

    fonts = ensure_fonts(cache_dir, args.force)
    run_checked([
        sys.executable,
        str(HERE / "gen_atlas.py"),
        str(out_dir / "charset.txt"),
        str(fonts["BIZUDPGothic-Bold.ttf"]),
        str(out_dir),
        "--line-heights", ATLAS_LINE_HEIGHTS,
        "--sizes", ATLAS_SIZES,
        "--small-font", str(fonts["BIZUDPGothic-Regular.ttf"]),
        "--small-max", SMALL_MAX,
    ])

    verify_outputs(out_dir)
    print("リリース用アセット生成: OK")


if __name__ == "__main__":
    main()
