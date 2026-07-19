$ErrorActionPreference = "Stop"
$cmd = Get-Command luajit -ErrorAction SilentlyContinue
$exe = if ($cmd) { $cmd.Source } else { Join-Path $env:LOCALAPPDATA "Programs\LuaJIT\bin\luajit.exe" }
if (-not (Test-Path -LiteralPath $exe)) {
    throw "LuaJIT 2.1 が見つかりません。PATHまたは既定のインストール先を確認してください。"
}
$root = Split-Path -Parent $PSScriptRoot
Push-Location (Join-Path $root "src")
try {
    & $exe (Join-Path $PSScriptRoot "test_regress.lua")
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
