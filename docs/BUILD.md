# 配布EXEのビルド

`BuildExe.bat` はリポジトリ直下に `PoB-JP.exe` を生成します。
署名証明書が設定されていればAuthenticode署名し、未設定なら未署名のまま
正常にビルドを完了します。

## 開発用ビルド

```powershell
python build/build_exe.py
```

証明書を指定しない場合は未署名EXEが生成されます。未署名EXEは
ウイルス対策製品の機械学習検知やSmartScreen警告の対象になりやすいため、
ReleaseではSHA-256を併記してください。

初回または `POBJP_REBUILD_ASSETS=1` のビルドでは、ピン留めしたPythonと
Pillowを `build/.asset-build/` に準備し、ゲーム辞書とフォントアトラスを
`build/generated_assets/` に生成します。どちらもGit管理外のビルドキャッシュで、
Python、Pillow、フォント本体は完成EXEに入りません。

## 任意: 署名済みリリースビルド

Windowsの証明書ストアにAuthenticodeコード署名証明書を登録し、SHA-1サムプリントを指定します。

```powershell
$env:POBJP_SIGN_CERT_SHA1 = "0123456789ABCDEF0123456789ABCDEF01234567"
$env:POBJP_REQUIRE_SIGNING = "1"
python build/build_exe.py
```

必要に応じて次も指定できます。

```powershell
$env:POBJP_SIGNTOOL = "C:\Program Files (x86)\Windows Kits\10\bin\<version>\x64\signtool.exe"
$env:POBJP_TIMESTAMP_URL = "http://timestamp.digicert.com"
```

`POBJP_REQUIRE_SIGNING=1` の場合、証明書未設定、署名失敗、または署名検証失敗で
ビルドを中止します。これは署名を必須にしたいCI向けです。通常の
`BuildExe.bat` は未署名ビルドを許可します。

## セキュリティ上の性質

- 利用者PCではC#製の単一EXEだけが動作し、Python、Pillow、PowerShellを起動・取得しません。
- 完成EXEはネットワーク通信を行いません。
- 完成EXEは外部JSONなどの追加データを読み込まず、ビルド時に生成・検証して内包したゲーム内辞書だけを配置します。
- ビルド用Python、Pillow、フォント素材はHTTPSで取得し、ピン留めしたSHA-256と一致した場合だけ使用します。
- 辞書、Lua、フォントアトラスは個別の.NETリソースとして埋め込み、ZIPや一時展開スクリプトを使用しません。
- インストール先は `Launch.lua` があるPoBフォルダに限定し、マニフェスト記載外のファイルは書き込みません。
