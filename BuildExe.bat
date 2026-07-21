@echo off
REM 証明書があればEXEへ署名し、なければ未署名の配布ZIPを生成する。
REM 署名を必須化するCIビルドは docs\BUILD.md を参照。
cd /d "%~dp0"
set "POBJP_REQUIRE_SIGNING=0"
set "POBJP_REBUILD_ASSETS=1"
where python >nul 2>nul
if errorlevel 1 (
  py -3 build\build_exe.py
) else (
  python build\build_exe.py
)
if errorlevel 1 (
  echo.
  echo BUILD FAILED - see docs\BUILD.md
) else (
  echo.
  echo build\releases\PoB-JP-v1.2.0.zip is ready.
  echo build\releases\PoB-JP-v1.2.0.zip.sha256.txt is ready.
  echo Extract the whole ZIP before running PoB-JP.exe.
  echo If no certificate was configured, the EXE is unsigned.
)
pause
