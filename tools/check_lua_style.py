#!/usr/bin/env python3
"""Luaファイルがプロジェクト採用のVERVE規約に沿うか検査する。"""

from __future__ import annotations

import re
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
LUA_DIRS = (ROOT / "src", ROOT / "tests")
JAPANESE = re.compile(r"[ぁ-んァ-ヶ一-龯々ー]")
NAMED_FUNCTION = re.compile(
    r"^\s*(?:local\s+)?function\s+[A-Za-z_][A-Za-z0-9_:.]*"
)
INLINE_BLOCK = re.compile(
    r"\b(?:then|do)\s+(?:return|break|[A-Za-z_][A-Za-z0-9_]*\s*=)"
)
UPPER_METHOD = re.compile(
    r"^\s*function\s+[A-Za-z][A-Za-z0-9]*\.[A-Z]"
)
SNAKE_LOCAL = re.compile(
    r"^\s*local\s+[a-z][A-Za-z0-9]*_[A-Za-z0-9_]+"
)


def is_data_line(line: str) -> bool:
    """行長制限から除外する長い文字列データかを返す。"""
    stripped = line.lstrip()
    return stripped.startswith(("[\"", "\"", "eq(", "assert("))


def check_file(path: Path) -> list[str]:
    """一つのLuaファイルを検査し、違反内容を返す。"""
    raw = path.read_bytes()
    relative = path.relative_to(ROOT)
    errors: list[str] = []

    if raw.startswith(b"\xef\xbb\xbf"):
        errors.append(f"{relative}: UTF-8のBOMを含んでいます")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as error:
        return [f"{relative}: UTF-8として読めません: {error}"]

    if "\r" in text:
        errors.append(f"{relative}: 改行コードがLFではありません")
    if "\t" in text:
        errors.append(f"{relative}: タブ文字を含んでいます")

    lines = text.splitlines()
    if not lines or lines[0].strip() != "--[[":
        errors.append(f"{relative}: ファイル先頭に複数行コメントがありません")

    for index, line in enumerate(lines):
        number = index + 1
        if len(line) > 120 and not is_data_line(line):
            errors.append(f"{relative}:{number}: 120文字を超えています")
        if UPPER_METHOD.search(line):
            errors.append(f"{relative}:{number}: メソッド名がcamelCaseではありません")
        if SNAKE_LOCAL.search(line):
            errors.append(f"{relative}:{number}: ローカル名がcamelCaseではありません")
        if not line.lstrip().startswith("[\"") and INLINE_BLOCK.search(line):
            errors.append(f"{relative}:{number}: 制御文の本体を改行してください")

        stripped = line.strip()
        if stripped.startswith("--") and stripped not in {"--[[", "]]--", "--"}:
            if not JAPANESE.search(stripped):
                errors.append(f"{relative}:{number}: コメントが日本語ではありません")

        if NAMED_FUNCTION.search(line):
            previous = index - 1
            while previous >= 0 and not lines[previous].strip():
                previous -= 1
            if previous < 0 or lines[previous].strip() != "]]--":
                errors.append(f"{relative}:{number}: 関数コメントがありません")

    return errors


def main() -> int:
    """すべてのLuaファイルを検査し、結果を標準出力へ表示する。"""
    files = sorted(
        path
        for directory in LUA_DIRS
        for path in directory.rglob("*.lua")
    )
    errors = [error for path in files for error in check_file(path)]
    if errors:
        print("\n".join(errors))
        return 1
    print(f"Lua規約チェック成功: {len(files)}ファイル")
    return 0


if __name__ == "__main__":
    sys.exit(main())
