# ============================================================
# Install-JP.ps1 : pob-jp-hook GUIインストーラ (Python不要)
#
# Windows 標準の PowerShell 5.1 + WinForms で動く。起動は
# 同梱の Setup.bat をダブルクリック (実行ポリシーをBypassで起動する)。
#
# 仕組み:
#   * パッチの中身は patch_manifest.json に定義されている
#     (gen_patch_manifest.py が patch_*.py から生成。手編集しない)
#   * このスクリプトは「リテラル文字列置換エンジン」+ GUI だけ。
#     エンジン規約 (Apply-Ops) は Python 側の鏡像実装で
#     install_jp.py と結果が完全一致することを検証済み
#
# エンジン規約 (1オペレーション = find → replace のリテラル置換):
#   * replace が find より長い (挿入系):
#       replace が本文にあれば適用済み→スキップ /
#       find があれば最初の1箇所を置換 / どちらも無ければ
#       optional なら無視、必須なら警告
#   * replace が短い (除去系・逆置換):
#       find を先に判定 (replace は本文に常在し得るため)
# ============================================================
param([string]$TargetPath = "")

# 失敗を必ず可視化する: コンソール出力 + install_error.log + 可能ならMessageBox
trap {
    $msg = "エラー: $($_.Exception.Message)`r`n$($_.ScriptStackTrace)"
    Write-Host $msg -ForegroundColor Red
    try {
        $logPath = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "install_error.log"
        Add-Content -Path $logPath -Value ("[" + (Get-Date) + "] " + $msg)
    } catch {}
    try { [System.Windows.Forms.MessageBox]::Show($msg, "pob-jp-hook エラー", "OK", "Error") | Out-Null } catch {}
    Write-Host "`r`n何かキーを押すと終了します..."
    $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
    exit 1
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# powershell.exe のタスクバーグループから分離し、このGUIを独立した
# アプリとして扱わせる。フォームの Icon プロパティだけでは Windows 11 が
# PowerShell のプロセスアイコンを採用する場合があるため、WM_SETICON も使う。
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class PoBJPWindowIcon
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessage(
        IntPtr hWnd, uint message, IntPtr wParam, IntPtr lParam);
}
"@
[void][PoBJPWindowIcon]::SetCurrentProcessExplicitAppUserModelID(
    "PathOfBuildingCommunity.PoBJP.Installer")
[System.Windows.Forms.Application]::EnableVisualStyles()

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# ---------- ファイル探索 ----------
# 2つのレイアウトで動く:
#   (a) 配布exeの実行時 … app.zip が %TEMP% にフラット展開される
#   (b) 開発リポジトリ  … src/runtime, dictionaries, assets に分かれている
# どちらでも同じスクリプトが動くよう、候補ディレクトリから探す。
function Resolve-AppFile([string]$name) {
    $dirs = @(
        $ScriptDir,
        (Join-Path $ScriptDir "..\src\runtime"),
        (Join-Path $ScriptDir "..\src\dictionaries"),
        (Join-Path $ScriptDir "..\src\assets"),
        (Join-Path $ScriptDir "..\tools"),
        (Split-Path -Parent $ScriptDir)
    )
    foreach ($d in $dirs) {
        $p = Join-Path $d $name
        if (Test-Path $p) { return (Resolve-Path $p).Path }
    }
    return $null
}

# ---------- マニフェスト読込 ----------
$ManifestPath = Resolve-AppFile "patch_manifest.json"
if (-not $ManifestPath) {
    [System.Windows.Forms.MessageBox]::Show(
        "patch_manifest.json が見つかりません。`n配布物一式を同じフォルダに置いてください。",
        "pob-jp-hook", "OK", "Error") | Out-Null
    exit 1
}
$Manifest = Get-Content $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

# ---------- 置換エンジン ----------
function Apply-Ops([string]$text, $ops, [ref]$warnings) {
    foreach ($o in $ops) {
        $f = $o.find; $r = $o.replace
        if ($r.Length -ge $f.Length) {
            # 挿入系: 適用済み判定を先に
            if ($text.Contains($r)) { continue }
            if ($text.Contains($f)) {
                $i = $text.IndexOf($f, [System.StringComparison]::Ordinal)
                $text = $text.Substring(0, $i) + $r + $text.Substring($i + $f.Length)
            } elseif (-not $o.optional) {
                $warnings.Value += ,($f.Substring(0, [Math]::Min(40, $f.Length)))
            }
        } else {
            # 除去系: find の存在を先に判定
            if ($text.Contains($f)) {
                $i = $text.IndexOf($f, [System.StringComparison]::Ordinal)
                $text = $text.Substring(0, $i) + $r + $text.Substring($i + $f.Length)
            } elseif ($text.Contains($r)) {
                continue
            } elseif (-not $o.optional) {
                $warnings.Value += ,($f.Substring(0, [Math]::Min(40, $f.Length)))
            }
        }
    }
    return $text
}

function Read-Utf8([string]$path) {
    # 改行を LF に正規化して返す。実環境の PoB ファイルは CRLF のことが
    # あり、パッチ定義 (patch_manifest.json) の find 文字列は LF を含む
    # ため、正規化しないと複数行アンカーがマッチしない。
    # LF で書き戻しても問題ない: PoB の UpdateCheck は
    # sha1(content) と sha1(content:gsub("\n","\r\n")) の両方で
    # 照合するので、LF ファイルはそのまま整合する
    # (Python 版インストーラもテキストモードで同じ正規化をしていた)。
    $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    return $text.Replace("`r`n", "`n")
}
function Write-Utf8([string]$path, [string]$text) {
    [System.IO.File]::WriteAllText($path, $text, $Utf8NoBom)
}

# ---------- PoB フォルダの自動検出 ----------
function Find-PoBCandidates {
    $cands = @()
    $roots = @(
        (Join-Path $env:ProgramData "Path of Building Community"),
        (Join-Path $env:ProgramData "Path of Building"),
        (Join-Path $env:LOCALAPPDATA "Programs\Path of Building Community"),
        "C:\Path of Building Community",
        "C:\Path of Building"
    )
    # レジストリのアンインストール情報からも探す
    foreach ($hive in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
                        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
                        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall")) {
        try {
            # 注意: ForEach-Object のスクリプトブロック内で $roots += とすると
            # 子スコープに新しい変数が作られて外側へ反映されない (PSの罠)。
            # foreach 文ならスコープが同じなので += が効く。
            foreach ($item in (Get-ChildItem $hive -ErrorAction SilentlyContinue)) {
                $prop = Get-ItemProperty $item.PSPath -ErrorAction SilentlyContinue
                if ($prop.DisplayName -like "Path of Building*" -and $prop.InstallLocation) {
                    # レジストリの InstallLocation は '"C:\...\"' のように
                    # 引用符で包まれていることがある → 剥がしてから使う
                    $loc = ([string]$prop.InstallLocation).Trim().Trim('"').Trim()
                    if ($loc) { $roots += $loc }
                }
            }
        } catch {}
    }
    foreach ($r in $roots) {
        if (-not $r) { continue }
        # 引用符・前後空白入りの不正なパスでも落ちないように掃除して検査
        $clean = ([string]$r).Trim().Trim('"').Trim()
        if (-not $clean) { continue }
        try {
            if (Test-Path -LiteralPath (Join-Path $clean "Launch.lua")) {
                $cands += $clean
            } elseif (Test-Path -LiteralPath (Join-Path $clean "src\Launch.lua")) {
                $cands += (Join-Path $clean "src")
            }
        } catch {}
    }
    return $cands | Select-Object -Unique
}

# ---------- Pythonランタイムの自動ブートストラップ ----------
# 配布物には フォント/アトラスPNG/ゲームデータ辞書 を含めない方針のため、
# インストール時に embeddable Python (公式のポータブル版, 約11MB) を
# インストーラのフォルダ内 (pyruntime\) に展開し、実績のある生成
# スクリプト (setup_assets.py → gen_atlas.py / gen_gamedict.py) を
# そのまま実行する。システムの Python には一切触れない。
$PyVersion = "3.12.8"
# Pythonランタイムとキャッシュは「一時フォルダ」に置き、アセット生成が
# 終わったら丸ごと削除する。配布物 (exe) を置いた場所には何も作らない
# —— 利用者が「変なファイルが増えた」と感じないようにするための方針。
$PyDir = Join-Path ([System.IO.Path]::GetTempPath()) ("pob-jp-py-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
$PyExe = Join-Path $PyDir "python.exe"

function Download-File([string]$url, [string]$dest, $log) {
    $log.AppendText("  ダウンロード: $url`r`n")
    [System.Windows.Forms.Application]::DoEvents()
    # TLS1.2 を明示 (古い .NET 既定だと python.org 等に繋がらない)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    (New-Object System.Net.WebClient).DownloadFile($url, $dest)
}

function Ensure-PyRuntime($log) {
    $log.AppendText("一時的な作業環境を準備しています (約15MB, 完了後に自動削除)...`r`n")
    New-Item -ItemType Directory -Force -Path $PyDir | Out-Null
    $tmpZip = Join-Path $env:TEMP "pyembed.zip"
    Download-File "https://www.python.org/ftp/python/$PyVersion/python-$PyVersion-embed-amd64.zip" $tmpZip $log
    Expand-Archive -Path $tmpZip -DestinationPath $PyDir -Force
    Remove-Item $tmpZip

    # embeddable版は site-packages が無効なので ._pth に追記して有効化する
    $pth = Get-ChildItem $PyDir -Filter "python3*._pth" | Select-Object -First 1
    if ($pth) {
        $content = Get-Content $pth.FullName -Raw
        if ($content -notmatch "site-packages") {
            Add-Content $pth.FullName "Lib\site-packages"
        }
    }
    $sitePkg = Join-Path $PyDir "Lib\site-packages"
    New-Item -ItemType Directory -Force -Path $sitePkg | Out-Null

    # Pillow (画像生成に必要) を PyPI から wheel 直取得して展開
    # (wheel は zip 形式。pip は embeddable に無いため使わない)
    $log.AppendText("  Pillow を取得しています...`r`n")
    [System.Windows.Forms.Application]::DoEvents()
    $meta = Invoke-RestMethod -Uri "https://pypi.org/pypi/Pillow/11.1.0/json" -UseBasicParsing
    $whl = $meta.urls | Where-Object { $_.filename -like "*cp312-cp312-win_amd64.whl" } | Select-Object -First 1
    if (-not $whl) { throw "Pillow の win_amd64 wheel が見つかりません" }
    $tmpWhl = Join-Path $env:TEMP "pillow.zip"
    Download-File $whl.url $tmpWhl $log
    Expand-Archive -Path $tmpWhl -DestinationPath $sitePkg -Force
    Remove-Item $tmpWhl

    & $PyExe -c "import PIL" 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Pythonランタイムの準備に失敗しました (PIL import不可)" }
    $log.AppendText("Pythonランタイム: 準備完了`r`n")
    return $true
}

function Generate-Assets([string]$base, $log, [bool]$force) {
    # 生成物が揃っていればスキップ (再生成チェック時は --force)。
    # 旧辞書にはノードID結合の公式フレーバー訳が無いため、
    # スキーママーカーが無ければ更新時に一度だけ再生成する。
    $glyphPath = Join-Path $base "JPGlyphs.lua"
    $dictPath = Join-Path $base "JPGameDict.lua"
    $dictCurrent = $false
    if (Test-Path $dictPath) {
        try {
            $dictHead = [System.IO.File]::ReadAllText($dictPath, [System.Text.Encoding]::UTF8)
            $dictCurrent = $dictHead.Contains("-- スキーマ: 2 (パッシブノードフレーバー)")
        } catch {}
    }
    $need = $force -or -not (Test-Path $glyphPath) -or -not (Test-Path $dictPath) -or -not $dictCurrent
    if (-not $need) {
        $log.AppendText("アセット: 生成済み (スキップ)`r`n")
        return
    }
    $code = 1
    $cacheDir = Join-Path ([System.IO.Path]::GetTempPath()) ("pob-jp-cache-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
    try {
        Ensure-PyRuntime $log | Out-Null
        $log.AppendText("アセットを生成しています (フォントDL+アトラス+ゲーム辞書, 数分かかります)...`r`n")
        # Pythonの出力をUTF-8で受ける (既定のcp932だとログが化ける)
        $env:PYTHONIOENCODING = "utf-8"
        $prevEnc = [Console]::OutputEncoding
        try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
        $setupAssets = Resolve-AppFile "setup_assets.py"
        if (-not $setupAssets) { throw "setup_assets.py が見つかりません" }
        $pyArgs = @($setupAssets, "--pob", $base, "--cache", $cacheDir)
        if ($force) { $pyArgs += "--force" }
        & $PyExe @pyArgs 2>&1 | ForEach-Object {
            $log.AppendText("$_`r`n")
            [System.Windows.Forms.Application]::DoEvents()
        }
        $code = $LASTEXITCODE
        try { [Console]::OutputEncoding = $prevEnc } catch {}
    } finally {
        # 一時環境 (Pythonランタイム + DLキャッシュ) を必ず削除する
        $log.AppendText("一時ファイルを削除しています...`r`n")
        [System.Windows.Forms.Application]::DoEvents()
        Remove-Item -Recurse -Force $PyDir -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $cacheDir -ErrorAction SilentlyContinue
    }
    if ($code -eq 2) {
        $log.AppendText("注意: ゲームデータ辞書は未生成です (UI翻訳は動作)。`r`n")
        $log.AppendText("      後でもう一度「インストール / 更新」を押すと再試行します。`r`n")
    } elseif ($code -ne 0) {
        throw "アセット生成に失敗しました (上のログを確認してください)"
    }
}

# ---------- インストール ----------
function Do-Install([string]$base, [System.Windows.Forms.TextBox]$log) {
    $bak = $Manifest.backupSuffix
    # 1. パッチ適用
    foreach ($p in $Manifest.patches) {
        $path = Join-Path $base ($p.path -replace "/", "\")
        if (-not (Test-Path $path)) {
            if ($p.required) { throw "$($p.path) が見つかりません。PoBフォルダを確認してください。" }
            $log.AppendText("警告: $($p.path) が見つからないためスキップ`r`n")
            continue
        }
        $text = Read-Utf8 $path
        $already = $false
        foreach ($m in $p.isPatchedIf) { if ($text.Contains($m)) { $already = $true } }
        $warn = @()
        $newText = Apply-Ops $text $p.apply ([ref]$warn)
        if ($newText -ne $text) {
            # 公式アップデート後は旧版の .jpbak を現在の原文で更新する。
            if (-not $already) { Copy-Item $path ($path + $bak) -Force }
            Write-Utf8 $path $newText
            $log.AppendText("$($p.path): $($p.label) を適用`r`n")
        } elseif ($already) {
            $log.AppendText("$($p.path): 適用済み (スキップ)`r`n")
        }
        if ($warn.Count -gt 0) {
            $log.AppendText("警告: $($p.path) のアンカーが見つかりません (PoBバージョン差異?)`r`n")
        }
    }
    # 2. 翻訳ファイルのコピー
    $copied = 0
    foreach ($f in $Manifest.copyFiles) {
        $src = Resolve-AppFile $f
        if ($src) {
            Copy-Item $src (Join-Path $base $f) -Force
            $copied++
        } else {
            $log.AppendText("警告: $f が見つかりません`r`n")
        }
    }
    $log.AppendText("翻訳ファイル $copied 件をコピー`r`n")
    # 3. アセット (フォントアトラス/ゲームデータ辞書) の自動生成
    Generate-Assets $base $log $chkForce.Checked
    $log.AppendText("`r`n=== 完了！PoB を起動してください ===`r`n")
    $log.AppendText("(ゲーム内で Ctrl+J → 日本語化設定メニュー)`r`n")
}

# ---------- アンインストール ----------
function Do-Uninstall([string]$base, [System.Windows.Forms.TextBox]$log) {
    $bak = $Manifest.backupSuffix
    foreach ($p in $Manifest.patches) {
        $path = Join-Path $base ($p.path -replace "/", "\")
        $bakPath = $path + $bak
        if (Test-Path $bakPath) {
            Copy-Item $bakPath $path -Force
            Remove-Item $bakPath
            $log.AppendText("$($p.path): バックアップから復元`r`n")
        } elseif (Test-Path $path) {
            # バックアップが無い場合は逆置換で原文へ戻す
            $text = Read-Utf8 $path
            $warn = @()
            $newText = Apply-Ops $text $p.unapply ([ref]$warn)
            if ($newText -ne $text) {
                Write-Utf8 $path $newText
                $log.AppendText("$($p.path): 逆置換で復元`r`n")
            }
        }
    }
    foreach ($f in ($Manifest.copyFiles + $Manifest.generatedFiles)) {
        # generatedFiles には JPFont_*.png のようなワイルドカードが含まれ得る
        $t = Join-Path $base $f
        Remove-Item $t -Force -ErrorAction SilentlyContinue
    }
    $log.AppendText("翻訳ファイルと生成アセットを削除`r`n")
    $log.AppendText("`r`n=== アンインストール完了 ===`r`n")
}

# ---------- GUI ----------
$form = New-Object System.Windows.Forms.Form
$form.Text = "PoB 日本語化 インストーラ (pob-jp-hook)"
$form.Size = New-Object System.Drawing.Size(560, 430)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false

# ランチャーは PowerShell を介してこの画面を開くため、明示しないと
# タスクバーに PowerShell の既定アイコンが表示される。
$formIcon = $null
$formIconPath = Resolve-AppFile "setup_icon.ico"
if ($formIconPath) {
    try {
        $formIcon = New-Object System.Drawing.Icon($formIconPath)
        $form.Icon = $formIcon
        $form.ShowIcon = $true
    } catch {
        # アイコンの読込失敗だけでインストーラ全体を停止させない。
        $formIcon = $null
    }
}

$form.Add_Shown({
    if ($formIcon) {
        # WM_SETICON: ICON_SMALL (0) と ICON_BIG (1) を、ウィンドウ生成後に設定。
        [void][PoBJPWindowIcon]::SendMessage(
            $form.Handle, 0x0080, [IntPtr]::Zero, $formIcon.Handle)
        [void][PoBJPWindowIcon]::SendMessage(
            $form.Handle, 0x0080, [IntPtr]1, $formIcon.Handle)
    }
})

$lbl = New-Object System.Windows.Forms.Label
$lbl.Text = "Path of Building のインストールフォルダ (Launch.lua があるフォルダ):"
$lbl.Location = New-Object System.Drawing.Point(12, 12)
$lbl.AutoSize = $true
$form.Controls.Add($lbl)

$txtPath = New-Object System.Windows.Forms.TextBox
$txtPath.Location = New-Object System.Drawing.Point(12, 34)
$txtPath.Size = New-Object System.Drawing.Size(440, 24)
$form.Controls.Add($txtPath)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = "参照..."
$btnBrowse.Location = New-Object System.Drawing.Point(458, 32)
$btnBrowse.Size = New-Object System.Drawing.Size(75, 26)
$form.Controls.Add($btnBrowse)

$lblStat = New-Object System.Windows.Forms.Label
$lblStat.Location = New-Object System.Drawing.Point(12, 64)
$lblStat.Size = New-Object System.Drawing.Size(520, 18)
$form.Controls.Add($lblStat)

$btnInstall = New-Object System.Windows.Forms.Button
$btnInstall.Text = "インストール / 更新"
$btnInstall.Location = New-Object System.Drawing.Point(12, 90)
$btnInstall.Size = New-Object System.Drawing.Size(200, 34)
$form.Controls.Add($btnInstall)

$btnUninstall = New-Object System.Windows.Forms.Button
$btnUninstall.Text = "アンインストール"
$btnUninstall.Location = New-Object System.Drawing.Point(224, 90)
$btnUninstall.Size = New-Object System.Drawing.Size(160, 34)
$form.Controls.Add($btnUninstall)

$chkForce = New-Object System.Windows.Forms.CheckBox
$chkForce.Text = "アセットを再生成 (フォント/辞書を作り直す)"
$chkForce.Location = New-Object System.Drawing.Point(396, 96)
$chkForce.Size = New-Object System.Drawing.Size(140, 40)
$form.Controls.Add($chkForce)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true
$log.ScrollBars = "Vertical"
$log.ReadOnly = $true
$log.Location = New-Object System.Drawing.Point(12, 136)
$log.Size = New-Object System.Drawing.Size(521, 245)
$log.Font = New-Object System.Drawing.Font("MS Gothic", 9)
$form.Controls.Add($log)

function Update-Status {
    $p = $txtPath.Text
    # 空文字や不正パスで Join-Path が terminating error にならないようガード
    $hasLaunch = $false
    $hasHook = $false
    if ($p) {
        try {
            $hasLaunch = Test-Path -LiteralPath (Join-Path $p "Launch.lua")
            if ($hasLaunch) { $hasHook = Test-Path -LiteralPath (Join-Path $p "JPHook.lua") }
        } catch {}
    }
    if ($hasLaunch) {
        if ($hasHook) {
            $lblStat.Text = "状態: 日本語化 導入済み (更新 / アンインストールが可能)"
            $lblStat.ForeColor = [System.Drawing.Color]::DarkGreen
        } else {
            $lblStat.Text = "状態: PoB を検出 (未導入)"
            $lblStat.ForeColor = [System.Drawing.Color]::DarkBlue
        }
        $btnInstall.Enabled = $true
        $btnUninstall.Enabled = $hasHook
    } else {
        $lblStat.Text = "状態: フォルダに Launch.lua が見つかりません"
        $lblStat.ForeColor = [System.Drawing.Color]::DarkRed
        $btnInstall.Enabled = $false
        $btnUninstall.Enabled = $false
    }
}

$txtPath.Add_TextChanged({ Update-Status })
$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Path of Building のフォルダを選択"
    if ($dlg.ShowDialog() -eq "OK") { $txtPath.Text = $dlg.SelectedPath }
})
$btnInstall.Add_Click({
    $log.Clear()
    try { Do-Install $txtPath.Text $log } catch {
        $log.AppendText("エラー: $($_.Exception.Message)`r`n")
    }
    Update-Status
})
$btnUninstall.Add_Click({
    $r = [System.Windows.Forms.MessageBox]::Show(
        "日本語化を完全に解除します。よろしいですか?", "確認", "YesNo", "Question")
    if ($r -eq "Yes") {
        $log.Clear()
        try { Do-Uninstall $txtPath.Text $log } catch {
            $log.AppendText("エラー: $($_.Exception.Message)`r`n")
        }
        Update-Status
    }
})

# 起動時の自動検出
if ($TargetPath) {
    $txtPath.Text = $TargetPath
} else {
    $found = Find-PoBCandidates
    if ($found.Count -gt 0) { $txtPath.Text = $found[0] }
}
Update-Status
$log.AppendText("PoB のフォルダを確認して「インストール / 更新」を押してください。`r`n")
$log.AppendText("(フォルダは自動検出済みの場合があります)`r`n")

try {
    [void]$form.ShowDialog()
} finally {
    if ($formIcon) { $formIcon.Dispose() }
    $form.Dispose()
}
