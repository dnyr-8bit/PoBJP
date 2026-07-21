$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

function Assert-Contains([string]$text, [string]$needle, [string]$source) {
    if (-not $text.Contains($needle)) {
        throw "$source`: 必要なセキュリティ処理がありません: $needle"
    }
}

function Assert-NotContains([string]$text, [string]$needle, [string]$source) {
    if ($text.Contains($needle)) {
        throw "$source`: 禁止された起動パターンです: $needle"
    }
}

$launcher = Get-Content -LiteralPath (Join-Path $root "build\launcher.cs") -Raw
$assets = Get-Content -LiteralPath (Join-Path $root "tools\setup_assets.py") -Raw
$builder = Get-Content -LiteralPath (Join-Path $root "build\build_exe.py") -Raw
$buildBat = Get-Content -LiteralPath (Join-Path $root "BuildExe.bat") -Raw
$updater = Get-Content -LiteralPath (Join-Path $root "src\runtime\JPHookUpdate.lua") -Raw
$format = Get-Content -LiteralPath (Join-Path $root "src\runtime\JPUpdateFormat.lua") -Raw

Assert-NotContains $launcher "powershell.exe" "launcher.cs"
Assert-NotContains $launcher "ExecutionPolicy" "launcher.cs"
Assert-NotContains $launcher "app.zip" "launcher.cs"
Assert-NotContains $launcher "Path.GetTempPath" "launcher.cs"
Assert-Contains $launcher "PayloadCatalog.WriteFile" "launcher.cs"
Assert-Contains $launcher "PayloadCatalog.VerifyAll" "launcher.cs"
Assert-Contains $launcher "SHA256.Create" "launcher.cs"
Assert-Contains $launcher "FileAttributes.ReparsePoint" "launcher.cs"
Assert-Contains $launcher "Application.ExecutablePath" "launcher.cs"
Assert-Contains $launcher 'Path.Combine(executableDirectory, "payload")' "launcher.cs"
Assert-Contains $launcher "--verify-payload" "launcher.cs"
Assert-Contains $launcher "--install" "launcher.cs"
Assert-Contains $launcher "--uninstall" "launcher.cs"
Assert-Contains $launcher "ゲーム内辞書: 検証済み同梱payloadを配置" "launcher.cs"
Assert-NotContains $launcher "LocalGameDictionary" "launcher.cs"
Assert-NotContains $launcher "GameDictionaryData" "launcher.cs"
Assert-NotContains $launcher '"JPGameDict.json"' "launcher.cs"
Assert-NotContains $launcher "System.Net" "launcher.cs"
Assert-NotContains $launcher "WebRequest" "launcher.cs"
Assert-NotContains $launcher "HttpWebRequest" "launcher.cs"
Assert-NotContains $launcher "github.com" "launcher.cs"
Assert-NotContains $launcher "生成済みアセットをオフラインで配置します" "launcher.cs"
Assert-Contains $launcher 'Replace("\n", Environment.NewLine)' "launcher.cs"
Assert-Contains $launcher "RichTextBoxScrollBars.ForcedVertical" "launcher.cs"

if (Test-Path -LiteralPath (Join-Path $root "installer\Install-JP.ps1")) {
    throw "旧PowerShellインストーラが残っています"
}
if (Test-Path -LiteralPath (Join-Path $root "installer\Setup.bat")) {
    throw "ExecutionPolicy Bypassを使う旧ランチャーが残っています"
}

Assert-Contains $assets "FONT_COMMIT" "setup_assets.py"
Assert-Contains $assets "sha256_file" "setup_assets.py"
Assert-Contains $builder "POBJP_REQUIRE_SIGNING" "build_exe.py"
Assert-Contains $builder "signtool" "build_exe.py"
Assert-Contains $builder "build_release_assets.py" "build_exe.py"
Assert-Contains $builder 'f"-resource:{payload_catalog},payload.catalog"' "build_exe.py"
Assert-Contains $builder 'zipfile.ZIP_DEFLATED' "build_exe.py"
Assert-Contains $builder 'payload_dir = release_dir / "payload"' "build_exe.py"
Assert-Contains $builder 'f"{RELEASE_NAME}.zip.sha256.txt"' "build_exe.py"
Assert-NotContains $builder '"-resource:{path},payload.{path.name}"' "build_exe.py"
Assert-NotContains $builder 'Install-JP.ps1' "build_exe.py"
Assert-Contains $builder 'name.lower() == "python.exe"' "build_exe.py"
Assert-Contains $builder 'name.lower().endswith(".ps1")' "build_exe.py"
Assert-NotContains $builder 'setup_assets.py",' "build_exe.py"
Assert-Contains $buildBat 'set "POBJP_REQUIRE_SIGNING=0"' "BuildExe.bat"
Assert-Contains $updater "launch.DownloadPage" "JPHookUpdate.lua"
Assert-Contains $updater "https://github.com/dnyr-8bit/PoBJP/releases/download/gamedict-latest/" "JPHookUpdate.lua"
Assert-Contains $updater "Format.validateComplete" "JPHookUpdate.lua"
Assert-NotContains $updater "CHECK_INTERVAL" "JPHookUpdate.lua"
Assert-NotContains $updater "loadstring" "JPHookUpdate.lua"
Assert-NotContains $updater "os.execute" "JPHookUpdate.lua"
Assert-NotContains $updater "io.popen" "JPHookUpdate.lua"
Assert-Contains $format "MAX_BYTES" "JPUpdateFormat.lua"
Assert-Contains $format 'MAGIC_DICT = "#POBJP-DICT 2"' "JPUpdateFormat.lua"
Write-Host "security hardening tests: OK"
