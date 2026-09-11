@echo off
REM Sign the EXE when a certificate is configured; otherwise build unsigned ZIP.
REM See docs\BUILD.md for CI builds that require signing.
cd /d "%~dp0"
echo.
echo PoB-JP release build
set "POBJP_RELEASE_VERSION="
set /p "POBJP_RELEASE_VERSION=Release version (example: v1.2.1): "
if not defined POBJP_RELEASE_VERSION (
  echo.
  echo BUILD FAILED - release version is required.
  pause
  exit /b 1
)
set "POBJP_RELEASE_VERSION=%POBJP_RELEASE_VERSION: =%"
if /i not "%POBJP_RELEASE_VERSION:~0,1%"=="v" set "POBJP_RELEASE_VERSION=v%POBJP_RELEASE_VERSION%"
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
  echo build\releases\PoB-JP-%POBJP_RELEASE_VERSION%.zip is ready.
  echo build\releases\PoB-JP-%POBJP_RELEASE_VERSION%.zip.sha256.txt is ready.
  echo Extract the whole ZIP before running PoB-JP.exe.
  echo If no certificate was configured, the EXE is unsigned.
)
pause
