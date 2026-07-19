@echo off
REM 実行ファイルを使わない予備ランチャー: PowerShell GUIインストーラーを起動する
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-JP.ps1"
pause
