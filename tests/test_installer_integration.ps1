$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$sourceExe = Join-Path $root "PoB-JP.exe"
if (-not (Test-Path -LiteralPath $sourceExe)) {
    Write-Host "installer integration: SKIP (PoB-JP.exe is not built)"
    exit 0
}

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("pobjp-installer-test-" + [Guid]::NewGuid().ToString("N"))
$resolvedTemp = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$resolvedTest = [System.IO.Path]::GetFullPath($testRoot)
if (-not $resolvedTest.StartsWith($resolvedTemp, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unexpected integration-test path: $resolvedTest"
}

function Invoke-Installer([string]$operation) {
    $process = Start-Process -FilePath $exe -ArgumentList @($operation, ('"' + $testRoot + '"')) -Wait -PassThru
    if ($process.ExitCode -ne 0) {
        throw "PoB-JP.exe $operation failed: $($process.ExitCode)"
    }
}

try {
    New-Item -ItemType Directory -Path $testRoot | Out-Null
    $exe = Join-Path $testRoot "PoB-JP.exe"
    Copy-Item -LiteralPath $sourceExe -Destination $exe
    [System.IO.File]::WriteAllText(
        (Join-Path $testRoot "JPGameDict.json"),
        '{"ExternalDictionaryMustNotLoad":true}',
        (New-Object System.Text.UTF8Encoding($false)))

    [System.IO.File]::WriteAllText(
        (Join-Path $testRoot "Launch.lua"),
        "function launch:OnInit()`nend`n",
        (New-Object System.Text.UTF8Encoding($false)))

    $verify = Start-Process -FilePath $exe -ArgumentList "--verify-payload" -Wait -PassThru
    if ($verify.ExitCode -ne 0) { throw "payload verification failed: $($verify.ExitCode)" }

    Invoke-Installer "--install"
    $launch = [System.IO.File]::ReadAllText((Join-Path $testRoot "Launch.lua"))
    if (-not $launch.Contains('pcall(LoadModule, "JPHook") -- JP-HOOK')) {
        throw "Launch.lua patch was not applied"
    }
    foreach ($required in @("JPHook.lua", "JPGameDict.lua", "JPGlyphs.lua", "JPFont_12.png", "JPFont.png")) {
        if (-not (Test-Path -LiteralPath (Join-Path $testRoot $required))) {
            throw "Installed payload is missing: $required"
        }
    }
    $installedDictionary = [System.IO.File]::ReadAllText((Join-Path $testRoot "JPGameDict.lua"))
    if (-not $installedDictionary.Contains("local exact = {}") -or
        -not $installedDictionary.Contains("local statmap = {}")) {
        throw "Embedded JPGameDict.lua was not installed"
    }
    if ($installedDictionary.Contains("ExternalDictionaryMustNotLoad")) {
        throw "External JPGameDict.json was read unexpectedly"
    }
    if (Get-ChildItem -LiteralPath $testRoot -Recurse -File | Where-Object { $_.Name -match 'python|pillow|\.ps1$' }) {
        throw "Runtime dependency was installed unexpectedly"
    }

    Invoke-Installer "--uninstall"
    $restored = [System.IO.File]::ReadAllText((Join-Path $testRoot "Launch.lua"))
    if ($restored.Contains("JP-HOOK")) { throw "Launch.lua patch was not removed" }
    foreach ($removed in @("JPHook.lua", "JPGameDict.lua", "JPGlyphs.lua", "JPFont_12.png", "JPFont.png")) {
        if (Test-Path -LiteralPath (Join-Path $testRoot $removed)) {
            throw "Uninstall left a payload file: $removed"
        }
    }
    Write-Host "installer integration: OK"
} finally {
    if (Test-Path -LiteralPath $resolvedTest) {
        Remove-Item -LiteralPath $resolvedTest -Recurse -Force
    }
}
