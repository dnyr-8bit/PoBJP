# 配布ZIPのビルド

`BuildExe.bat` は入力した版に応じて `build/releases/PoB-JP-vX.Y.Z.zip` と、
ZIP確認用の `build/releases/PoB-JP-vX.Y.Z.zip.sha256.txt` を生成します。
ZIPには小型の `PoB-JP.exe` と検証対象の `payload` が含まれます。
署名証明書が設定されていればAuthenticode署名し、未設定なら未署名のまま
正常にビルドを完了します。

## 開発用ビルド

通常はリポジトリ直下の `BuildExe.bat` を実行し、表示されたプロンプトへ
`v1.2.1` のようなリリース版を入力します。入力した版がZIP名へ反映されます。

```powershell
python build/build_exe.py
```

証明書を指定しない場合はZIP内に未署名EXEが生成されます。未署名EXEは
ウイルス対策製品の機械学習検知やSmartScreen警告の対象になりやすいため、
ReleaseではSHA-256を併記してください。

初回または `POBJP_REBUILD_ASSETS=1` のビルドでは、ピン留めしたPythonと
Pillowを `build/.asset-build/` に準備し、ゲーム辞書とフォントアトラスを
`build/generated_assets/` に生成します。どちらもGit管理外のビルドキャッシュで、
PythonとPillowは配布物に入りません。生成されたフォントと辞書は、完成EXEではなく
ZIP内の `payload` に配置されます。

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

- 利用者PCでは小型C#インストーラだけが動作し、Python、Pillow、PowerShellを起動・取得しません。
- 完成EXEは外部JSONを読み込まず、ネットワーク通信もしません。インストール後の辞書更新はPoB本体のHTTPS機能がデータ専用パッケージを取得します。
- 更新パッケージはLuaコードとして実行せず、16MiB、30万行、セクション別件数、文字列長、形式、SHA-256を検証してから翻訳テーブルへ適用します。
- ビルド用Python、Pillow、フォント素材はHTTPSで取得し、ピン留めしたSHA-256と一致した場合だけ使用します。
- 辞書、Lua、フォントアトラスはZIP内の `payload` として配布します。EXEは埋め込みカタログのファイル名、容量、SHA-256と一致した通常ファイルだけを使用します。
- payloadの欠損、改変、シンボリックリンク／再解析ポイントを検出した場合はインストールを中止します。
- BATや一時展開スクリプトは使用しません。ZIPは利用者が通常の操作で全体を展開します。
- インストール先は `Launch.lua` があるPoBフォルダに限定し、マニフェスト記載外のファイルは書き込みません。

## 辞書更新パッケージ

ローカル生成例:

```powershell
python tools/gen_gamedict.py --fetch --out build/generated_assets/JPGameDict.lua
python tools/gen_dict_release.py --out release_update `
  --game-dict build/generated_assets/JPGameDict.lua --strict-charset
```

`.github/workflows/update-dictionaries.yml`は毎日および手動実行で同じ処理を行い、
固定Release `gamedict-latest` の次の2ファイルを上書きします。

- `pobjp_dictionary_v2.dat`
- `pobjp_dictionary_version.txt`

フォントアトラスにない新しい文字が含まれる場合は公開を失敗させます。その場合は
`src/assets/charset.txt`とフォントを更新した新しい配布ZIPを先に公開してください。
