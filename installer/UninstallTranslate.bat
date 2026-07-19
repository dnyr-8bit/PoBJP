@echo off
REM 開発用CLI: 日本語化を解除する
cd /d "%~dp0"
python install_jp.py %1 --uninstall
pause
