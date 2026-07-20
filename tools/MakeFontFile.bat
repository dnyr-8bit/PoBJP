@echo off
REM PoBフォルダー内のフォントアトラスを再生成する
REM 使い方: MakeFontFile.bat "C:\Path of Building"
cd /d "%~dp0"
python setup_assets.py --pob %1 --force --skip-gamedict
pause
