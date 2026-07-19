@echo off
REM 開発用CLI: PoBフォルダーへ日本語化を適用する
cd /d "%~dp0"
python install_jp.py %1
pause
