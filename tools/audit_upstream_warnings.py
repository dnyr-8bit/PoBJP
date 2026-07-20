#!/usr/bin/env python3
r"""PoB上流ソースのサイドバー警告と日本語辞書の対応状況を検査する。

使い方:
    python tools/audit_upstream_warnings.py --pob-source C:\path\to\PathOfBuilding

上流で警告が追加されたときに未翻訳を検出するための保守用ツール。
Build.lua の警告リスト追加と BuildDisplayStats.lua の warnFunc を対象にする。
"""

import argparse
import re
from pathlib import Path


LUA_STRING = re.compile(r'"((?:\\.|[^"\\])*)"')
DICT_KEY = re.compile(r'^\s*\["((?:\\.|[^"\\])*)"\]\s*=')

# 可変部分は JPTranslate.lua で分解し、名前やスロットを再翻訳する。
DYNAMIC_PREFIXES = (
    "You do not meet the Strength requirement of ",
    "You do not meet the Dexterity requirement of ",
    "You do not meet the Intelligence requirement of ",
    "You do not meet the Omniscience requirement of ",
    "You do not have enough ",
    "You have too many gems in your ",
    "You are exceeding jewel limit with the jewel ",
    "You have eligible items missing an anoint: ",
)


def unescape_lua(value: str) -> str:
    return value.replace(r'\"', '"').replace(r'\\', '\\').replace(r'\n', '\n')


def strings_on_line(line: str) -> list[str]:
    return [unescape_lua(match.group(1)) for match in LUA_STRING.finditer(line)]


def extract_warnings(source: Path) -> set[str]:
    build = source / "src" / "Modules" / "Build.lua"
    stats = source / "src" / "Modules" / "BuildDisplayStats.lua"
    if not build.is_file() or not stats.is_file():
        raise FileNotFoundError("src/Modules/Build.lua と BuildDisplayStats.lua が必要です")

    warnings: set[str] = set()
    for line in build.read_text(encoding="utf-8").splitlines():
        if "InsertIfNew(self.controls.warnings.lines" in line:
            candidates = strings_on_line(line)
            if candidates:
                warnings.add(candidates[0])
        elif 'local line = "You do not have enough ' in line:
            warnings.add("You do not have enough ")

    for line in stats.read_text(encoding="utf-8").splitlines():
        if "warnFunc" not in line:
            continue
        candidates = strings_on_line(line)
        # stat/label等も同じ行にあるため、警告文だけを選ぶ。
        for value in candidates:
            if ("exceeds in game limit" in value
                    or value.startswith("You ")
                    or value.startswith("Your ")):
                warnings.add(value)
    return warnings


def read_dict_keys(path: Path) -> set[str]:
    keys: set[str] = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        match = DICT_KEY.match(line)
        if match:
            keys.add(unescape_lua(match.group(1)))
    return keys


def is_covered(warning: str, exact_keys: set[str]) -> bool:
    if warning in exact_keys:
        return True
    return any(warning.startswith(prefix) or prefix.startswith(warning)
               for prefix in DYNAMIC_PREFIXES)


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pob-source", type=Path, required=True,
                        help="PathOfBuildingリポジトリのルート")
    parser.add_argument("--dict", type=Path,
                        default=root / "src" / "dictionaries" / "JPDict.lua")
    args = parser.parse_args()

    warnings = extract_warnings(args.pob_source)
    exact_keys = read_dict_keys(args.dict)
    missing = sorted(w for w in warnings if not is_covered(w, exact_keys))

    print(f"上流警告: {len(warnings)} 件")
    print(f"翻訳対応: {len(warnings) - len(missing)} 件")
    if missing:
        print(f"未対応: {len(missing)} 件")
        for warning in missing:
            print(f"  - {warning}")
        return 1
    print("未対応: 0 件")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
