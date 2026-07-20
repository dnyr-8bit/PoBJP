@echo off
REM ゲームデータ辞書を再生成する（インターネット接続が必要）
cd /d "%~dp0"
python gen_gamedict.py --fetch --out "..\src\dictionaries\JPGameDict.lua"
pause
