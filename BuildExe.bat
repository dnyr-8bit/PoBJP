@echo off
REM Windows標準のC#コンパイラを使ってPoB-JP.exeをビルドする
cd /d "%~dp0"
python build\build_exe.py
if errorlevel 1 (
  echo.
  echo BUILD FAILED - see docs\BUILD.md
) else (
  echo.
  echo PoB-JP.exe is ready. Distribute this file.
)
pause
