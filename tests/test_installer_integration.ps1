$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$releaseDir = Join-Path $root "build\releases\PoB-JP-v1.2.0"
$sourceExe = Join-Path $releaseDir "PoB-JP.exe"
$sourcePayload = Join-Path $releaseDir "payload"
$sourceZip = Join-Path $root "build\releases\PoB-JP-v1.2.0.zip"
$sourceZipChecksum = Join-Path $root "build\releases\PoB-JP-v1.2.0.zip.sha256.txt"
if (-not (Test-Path -LiteralPath $sourceExe) -or
    -not (Test-Path -LiteralPath $sourcePayload) -or
    -not (Test-Path -LiteralPath $sourceZip) -or
    -not (Test-Path -LiteralPath $sourceZipChecksum)) {
    Write-Host "installer integration: SKIP (release ZIP is not built)"
    exit 0
}

$expectedZipChecksum = ((Get-Content -LiteralPath $sourceZipChecksum -Raw) -split '\s+')[0]
$actualZipChecksum = (Get-FileHash -LiteralPath $sourceZip -Algorithm SHA256).Hash
if ($expectedZipChecksum -ne $actualZipChecksum) {
    throw "Release ZIP SHA-256 does not match its checksum file"
}

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("pobjp-installer-test-" + [Guid]::NewGuid().ToString("N"))
$resolvedTemp = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$resolvedTest = [System.IO.Path]::GetFullPath($testRoot)
if (-not $resolvedTest.StartsWith($resolvedTemp, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unexpected integration-test path: $resolvedTest"
}

function Invoke-Installer([string]$operation) {
    $process = Start-Process -FilePath $exe -ArgumentList @($operation, ('"' + $targetRoot + '"')) -Wait -PassThru
    if ($process.ExitCode -ne 0) {
        throw "PoB-JP.exe $operation failed: $($process.ExitCode)"
    }
}

try {
    $packageRoot = Join-Path $testRoot "package"
    $targetRoot = Join-Path $testRoot "target"
    New-Item -ItemType Directory -Path $packageRoot,$targetRoot | Out-Null
    $exe = Join-Path $packageRoot "PoB-JP.exe"
    Copy-Item -LiteralPath $sourceExe -Destination $exe
    Copy-Item -LiteralPath $sourcePayload -Destination (Join-Path $packageRoot "payload") -Recurse

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($sourceZip)
    try {
        $entries = @($archive.Entries | ForEach-Object { $_.FullName })
        foreach ($requiredEntry in @("PoB-JP.exe", "payload/JPHook.lua", "payload/JPGameDict.lua")) {
            if ($entries -notcontains $requiredEntry) { throw "Release ZIP entry is missing: $requiredEntry" }
        }
        if ($entries -contains "SHA256SUMS.txt") { throw "Release ZIP contains obsolete SHA256SUMS.txt" }
        if ($entries | Where-Object { $_ -match '(?i)(^|/)(python|pillow)|\.(ps1|bat)$' }) {
            throw "Release ZIP contains a forbidden runtime dependency"
        }
    } finally {
        $archive.Dispose()
    }

    [System.IO.File]::WriteAllText(
        (Join-Path $targetRoot "JPGameDict.json"),
        '{"ExternalDictionaryMustNotLoad":true}',
        (New-Object System.Text.UTF8Encoding($false)))

    [System.IO.File]::WriteAllText(
        (Join-Path $targetRoot "Launch.lua"),
        "function launch:OnInit()`nend`n",
        (New-Object System.Text.UTF8Encoding($false)))

    $verify = Start-Process -FilePath $exe -ArgumentList "--verify-payload" -Wait -PassThru
    if ($verify.ExitCode -ne 0) { throw "payload verification failed: $($verify.ExitCode)" }

    $tamperedFile = Join-Path $packageRoot "payload\JPDict.lua"
    [System.IO.File]::AppendAllText($tamperedFile, "`n-- tampered")
    $tampered = Start-Process -FilePath $exe -ArgumentList "--verify-payload" -Wait -PassThru
    if ($tampered.ExitCode -eq 0) { throw "Tampered payload was accepted" }
    Copy-Item -LiteralPath (Join-Path $sourcePayload "JPDict.lua") -Destination $tamperedFile -Force
    $restoredPayload = Start-Process -FilePath $exe -ArgumentList "--verify-payload" -Wait -PassThru
    if ($restoredPayload.ExitCode -ne 0) { throw "Restored payload verification failed" }

    $missingFile = Join-Path $packageRoot "payload\JPWords.lua"
    $heldFile = $missingFile + ".missing"
    Move-Item -LiteralPath $missingFile -Destination $heldFile
    $missing = Start-Process -FilePath $exe -ArgumentList "--verify-payload" -Wait -PassThru
    if ($missing.ExitCode -eq 0) { throw "Missing payload was accepted" }
    Move-Item -LiteralPath $heldFile -Destination $missingFile

    Invoke-Installer "--install"
    $launch = [System.IO.File]::ReadAllText((Join-Path $targetRoot "Launch.lua"))
    if (-not $launch.Contains('pcall(LoadModule, "JPHook") -- JP-HOOK')) {
        throw "Launch.lua patch was not applied"
    }
    foreach ($required in @("JPHook.lua", "JPHookUpdate.lua", "JPUpdateFormat.lua",
            "JPGameDict.lua", "JPGlyphs.lua", "JPFont_12.png", "JPFont.png")) {
        if (-not (Test-Path -LiteralPath (Join-Path $targetRoot $required))) {
            throw "Installed payload is missing: $required"
        }
    }
    $installedDictionary = [System.IO.File]::ReadAllText((Join-Path $targetRoot "JPGameDict.lua"))
    if (-not $installedDictionary.Contains("local exact = {}") -or
        -not $installedDictionary.Contains("local statmap = {}")) {
        throw "Embedded JPGameDict.lua was not installed"
    }
    if ($installedDictionary.Contains("ExternalDictionaryMustNotLoad")) {
        throw "External JPGameDict.json was read unexpectedly"
    }
    [System.IO.File]::WriteAllText((Join-Path $targetRoot "PoBJPDictionary.dat"), "test")
    [System.IO.File]::WriteAllText((Join-Path $targetRoot "PoBJPDictionary.state"), "test")
    if (Get-ChildItem -LiteralPath $targetRoot -Recurse -File | Where-Object { $_.Name -match 'python|pillow|\.ps1$' }) {
        throw "Runtime dependency was installed unexpectedly"
    }

    Invoke-Installer "--uninstall"
    $restored = [System.IO.File]::ReadAllText((Join-Path $targetRoot "Launch.lua"))
    if ($restored.Contains("JP-HOOK")) { throw "Launch.lua patch was not removed" }
    foreach ($removed in @("JPHook.lua", "JPHookUpdate.lua", "JPUpdateFormat.lua",
            "JPGameDict.lua", "JPGlyphs.lua", "JPFont_12.png", "JPFont.png",
            "PoBJPDictionary.dat", "PoBJPDictionary.state")) {
        if (Test-Path -LiteralPath (Join-Path $targetRoot $removed)) {
            throw "Uninstall left a payload file: $removed"
        }
    }
    Write-Host "installer integration: OK"
} finally {
    if (Test-Path -LiteralPath $resolvedTest) {
        Remove-Item -LiteralPath $resolvedTest -Recurse -Force
    }
}
