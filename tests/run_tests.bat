@echo off
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0run_tests.ps1"
exit /b %errorlevel%
