$ErrorActionPreference = "Stop"
$cmd = Get-Command luajit -ErrorAction SilentlyContinue
$exe = if ($cmd) { $cmd.Source } else { Join-Path $env:LOCALAPPDATA "Programs\LuaJIT\bin\luajit.exe" }
if (-not (Test-Path -LiteralPath $exe)) {
    throw "LuaJIT 2.1 が見つかりません。PATHまたは既定のインストール先を確認してください。"
}
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot "test_security_hardening.ps1")
& (Join-Path $PSScriptRoot "test_installer_integration.ps1")
Push-Location (Join-Path $root "src")
try {
    & $exe (Join-Path $PSScriptRoot "test_regress.lua")
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
    & $exe (Join-Path $PSScriptRoot "test_update.lua")
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
    & $exe (Join-Path $PSScriptRoot "test_pob_update.lua")
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
