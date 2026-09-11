--[[
    辞書データの自動更新を管理する。

    通信はPoB本体の launch:DownloadPage (HTTPS) をそのまま利用し、
    このモジュール自身は一切のネットワークコードを持たない。取得した
    内容は JPUpdateFormat.lua の厳格なパーサで「データとして」解析する
    だけで、Luaコードとして評価・実行することは決してない。

    PoB-JP.exe には通信処理を追加しないこと。インストーラへダウンロード
    機能を持たせるとウイルス対策ソフトのダウンローダ検知に該当するため、
    更新は必ずこのランタイム側で行う。
]]--

-- データ専用の固定Release。EXEのReleaseとは分離し、同じURLを上書きする。
local UPDATE_BASE = "https://github.com/dnyr-8bit/PoBJP/releases/download/gamedict-latest/"
local RELEASE_PAGE = "https://github.com/dnyr-8bit/PoBJP/releases/latest"
-- 取得元で公開するバージョン情報ファイル名。
local VERSION_NAME = "pobjp_dictionary_version.txt"
local DATA_NAME = "pobjp_dictionary_v2.dat"
-- ダウンロード済み辞書データの保存先ファイル名。
local DATA_FILE = "PoBJPDictionary.dat"
-- 自動更新の状態ファイル名。
local STATE_FILE = "PoBJPDictionary.state"
-- DownloadPage の準備が整うまで待機する最短フレーム数。
local WAIT_FRAMES = 60
-- 準備判定に失敗し続けた場合に強制的に試行するフレーム数。
local FORCE_FRAMES = 600

--[[
    更新コンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local Update = JpHook.Update
    local formatOk, Format = JpHook.tryLoadModule("JPUpdateFormat", "table")
    if not formatOk then
        Format = nil
    end

    --[[
        PoBのコンソールが利用可能な場合だけログを出力する。
    ]]--
    local function log(formatText, ...)
        if _G.ConPrintf then
            ConPrintf("JPHook update: " .. formatText, ...)
        end
    end

    --[[
        ファイルの内容を読み込む。存在しない場合はnilを返す。
    ]]--
    local function readFile(path, maximum)
        local file = io.open(path, "rb")
        if not file then
            return nil
        end
        local content = file:read((maximum or Format.MAX_BYTES) + 1)
        file:close()
        if #content > (maximum or Format.MAX_BYTES) then
            return nil, "ファイルが大きすぎます"
        end
        return content
    end

    --[[
        ファイルを読み込まずに存在だけを確認する。
    ]]--
    local function fileExists(path)
        local file = io.open(path, "rb")
        if not file then
            return false
        end
        file:close()
        return true
    end

    --[[
        一時ファイルを経由してファイルを書き込む。
    ]]--
    local function writeFile(path, content)
        local temporary = path .. ".tmp"
        local backup = path .. ".bak"
        os.remove(temporary)
        local file = io.open(temporary, "wb")
        if not file then
            return false
        end
        file:write(content)
        file:close()
        os.remove(backup)
        local hadOld = fileExists(path)
        if hadOld and not os.rename(path, backup) then
            os.remove(temporary)
            return false
        end
        if os.rename(temporary, path) then
            os.remove(backup)
            return true
        end
        os.remove(temporary)
        if hadOld then
            os.rename(backup, path)
        end
        return false
    end

    --[[
        状態ファイルを読み込む。壊れている場合は既定値を返す。
    ]]--
    local function loadState()
        local state = nil
        local content = readFile(STATE_FILE, 4096)
        if content and Format then
            state = Format.parseKeyValues(content, Format.MAGIC_STATE)
        end
        state = state or {}
        return {
            hook = state.hook,
            version = state.version,
            auto = state.auto ~= "0",
            translation = state.translation ~= "0",
            itemimport = state.itemimport ~= "0",
            lastcheck = tonumber(state.lastcheck) or 0,
            dismissedexe = state.dismissedexe,
            sha256 = state.sha256,
            size = tonumber(state.size),
        }
    end

    --[[
        状態ファイルを保存する。
    ]]--
    local function saveState(ctx)
        if not Format then
            return
        end
        local state = ctx.updateState
        writeFile(STATE_FILE, Format.serializeKeyValues({
            hook = ctx.version,
            version = state.version or "0",
            auto = state.auto and "1" or "0",
            translation = state.translation and "1" or "0",
            itemimport = state.itemimport and "1" or "0",
            lastcheck = tostring(state.lastcheck or 0),
            dismissedexe = state.dismissedexe or "0",
            sha256 = state.sha256 or "0",
            size = tostring(state.size or 0),
        }, Format.MAGIC_STATE))
    end

    --[[
        解析済みパッケージを実行中の翻訳環境へ反映する。
    ]]--
    local function applyPackage(ctx, package)
        local dict = {
            exact = package.ui.exact,
            patterns = package.ui.patterns,
            preferManual = package.ui.preferManual,
        }
        JpHook.Dict.applyUi(ctx, dict)
        JpHook.Dict.applyGame(ctx, package.game)
        JpHook.Dict.applyWords(ctx, package.words)
        if _G.JpTranslateReload then
            _G.JpTranslateReload(dict, package.game, package.words)
        end
        if _G.JpResetReverse then
            _G.JpResetReverse()
        end
        if ctx.clearLayoutCache then
            ctx.clearLayoutCache()
        end
        ctx.dictVersion = package.version
    end

    --[[
        起動時に、保存済みの更新パッケージがあれば読み込んで適用する。
    ]]--
    local function applyLocalPackage(ctx)
        if not Format then
            return
        end
        local function discardLocalPackage(message, ...)
            os.remove(DATA_FILE)
            ctx.updateState.version = nil
            ctx.updateState.sha256 = nil
            ctx.updateState.size = nil
            saveState(ctx)
            log(message, ...)
        end
        if ctx.updateState.hook and ctx.updateState.hook ~= ctx.version then
            -- フック更新後は同梱辞書の方が新しい可能性があるため、
            -- 旧バージョンで取得したパッケージを破棄する。
            discardLocalPackage("フック更新に伴い保存済み辞書を破棄しました")
            return
        end
        local content, readErr = readFile(DATA_FILE, Format.MAX_BYTES)
        if not content then
            if readErr then
                discardLocalPackage("保存済み辞書を読み込めないため破棄しました: %s", readErr)
            end
            return
        end
        if not ctx.updateState.size or #content ~= ctx.updateState.size
            or not ctx.updateState.sha256 or not Format.sha256
            or Format.sha256(content):lower() ~= ctx.updateState.sha256:lower() then
            discardLocalPackage("保存済み辞書の整合性検証に失敗したため破棄しました")
            return
        end
        local package, parseErr = Format.parsePackage(content)
        if not package then
            discardLocalPackage("保存済み辞書が壊れているため破棄しました: %s", parseErr)
            return
        end
        local complete, completeErr = Format.validateComplete(package)
        if not complete then
            discardLocalPackage("保存済み辞書が不完全なため破棄しました: %s", completeErr)
            return
        end
        local applied, applyErr = pcall(applyPackage, ctx, package)
        if applied then
            log("保存済み辞書 %s を適用しました", package.version)
        else
            log("保存済み辞書の適用に失敗: %s", tostring(applyErr))
        end
    end

    --[[
        PoBのDownloadPageで1つのURLを取得し、本文をコールバックへ渡す。
        新旧どちらの応答形式 (テーブル/文字列) にも対応する。
    ]]--
    local function download(url, callback)
        if not (_G.launch and launch.DownloadPage) then
            callback(nil, "DownloadPage が利用できません")
            return
        end
        local called, callErr = pcall(function()
            launch:DownloadPage(url, function(response, errMsg)
                local body = response
                if type(response) == "table" then
                    body = response.body
                end
                if errMsg then
                    callback(nil, tostring(errMsg))
                elseif type(body) ~= "string" or #body == 0 then
                    callback(nil, "空の応答")
                else
                    callback(body)
                end
            end, {})
        end)
        if not called then
            callback(nil, tostring(callErr))
        end
    end

    --[[
        取得した辞書データを検証し、保存して適用する。
    ]]--
    local function acceptData(ctx, remote, body, callback)
        local expectedSize = tonumber(remote.size)
        if not expectedSize or expectedSize < 100000 or expectedSize > Format.MAX_BYTES
            or #body ~= expectedSize then
            callback(false, "サイズが一致しません")
            return
        end
        if not Format.sha256 or not remote.sha256
            or not remote.sha256:match("^[0-9a-fA-F]+$") or #remote.sha256 ~= 64
            or Format.sha256(body):lower() ~= remote.sha256:lower() then
            callback(false, "sha256 が一致しません")
            return
        end
        local package, parseErr = Format.parsePackage(body)
        if not package then
            callback(false, "解析に失敗: " .. parseErr)
            return
        end
        if package.version ~= remote.version then
            callback(false, "バージョン表記が一致しません")
            return
        end
        local complete, completeErr = Format.validateComplete(package)
        if not complete then
            callback(false, "辞書が不完全です: " .. completeErr)
            return
        end
        if not writeFile(DATA_FILE, body) then
            callback(false, "保存に失敗しました")
            return
        end
        local applied, applyErr = pcall(applyPackage, ctx, package)
        if not applied then
            callback(false, "適用に失敗: " .. tostring(applyErr))
            return
        end
        ctx.updateState.version = package.version
        ctx.updateState.sha256 = remote.sha256:lower()
        ctx.updateState.size = expectedSize
        saveState(ctx)
        callback(true, "辞書を " .. package.version .. " へ更新しました")
    end

    --[[
        本体exeの新版を通知する。ダウンロードは行わず、確認を得てから
        既定のブラウザでダウンロードページを開くだけに留める。
    ]]--
    local function notifyExeUpdate(ctx)
        local version = ctx.exeUpdateVersion
        if ctx.updateState.dismissedexe == version then
            return
        end
        ctx.updateState.dismissedexe = version
        saveState(ctx)
        if not (_G.main and main.OpenConfirmPopup) then
            return
        end
        main:OpenConfirmPopup("PoB-JP 更新", "PoB-JP本体の新しい版 v" .. version
            .. " が公開されています。\nダウンロードページを開きますか?\n\n"
            .. "(辞書と違い、本体の更新はダウンロードした PoB-JP.exe の\n"
            .. "再実行が必要です。この通知は新しい版ごとに一度だけ表示されます)",
            "ページを開く", function()
                if _G.OpenURL then
                    OpenURL(ctx.releasePage)
                end
            end)
    end

    --[[
        バージョン情報を取得し、新しい辞書があれば取得と適用まで行う。
    ]]--
    local function performCheck(ctx, callback)
        download(ctx.updateBase .. VERSION_NAME, function(body, downloadErr)
            if not body then
                callback(false, "バージョン確認に失敗: " .. downloadErr)
                return
            end
            if #body > 4096 then
                callback(false, "バージョン情報が大きすぎます")
                return
            end
            local remote, parseErr = Format.parseKeyValues(body, Format.MAGIC_VER)
            if not remote or not remote.version or not remote.data or not remote.minhook
                or not remote.sha256 or not remote.size then
                callback(false, "バージョン情報が不正です: " .. tostring(parseErr))
                return
            end
            if remote.data ~= DATA_NAME then
                callback(false, "データファイル名が不正です")
                return
            end
            --[[
                ドット区切りの数値バージョンだけを受け入れる。
            ]]--
            local function validVersion(value)
                return value and value:match("^%d[%d%.]*%d$")
                    and not value:find("..", 1, true)
            end
            if not validVersion(remote.version) or not validVersion(remote.minhook)
                or (remote.exever and not validVersion(remote.exever)) then
                callback(false, "バージョン表記が不正です")
                return
            end
            ctx.updateState.lastcheck = os.time()
            saveState(ctx)
            local exeSuffix = ""
            if remote.exever and Format.isNewer(remote.exever, ctx.version) then
                ctx.exeUpdateVersion = remote.exever
                notifyExeUpdate(ctx)
                exeSuffix = "\nPoB-JP本体の新しい版 v" .. remote.exever
                    .. " が公開されています (Ctrl+Jメニューから入手できます)"
            end
            if remote.minhook and Format.isNewer(remote.minhook, ctx.version) then
                callback(false, "この辞書には新しい版のPoB-JPが必要です" .. exeSuffix)
                return
            end
            local current = ctx.dictVersion or "0"
            if not Format.isNewer(remote.version, current) then
                callback(true, "辞書は最新です (" .. current .. ")" .. exeSuffix)
                return
            end
            download(ctx.updateBase .. remote.data, function(dataBody, dataErr)
                if not dataBody then
                    callback(false, "辞書の取得に失敗: " .. dataErr)
                    return
                end
                acceptData(ctx, remote, dataBody, function(ok, message)
                    callback(ok, message .. exeSuffix)
                end)
            end)
        end)
    end

    --[[
        毎フレーム呼ばれ、準備が整った時点で一度だけ自動チェックを行う。
    ]]--
    function Update.poll(ctx)
        if ctx.updateChecked or not ctx.updateConfigured or not ctx.updateState.auto then
            return
        end
        ctx.updateFrames = ctx.updateFrames + 1
        if ctx.updateFrames < WAIT_FRAMES then
            return
        end
        local ready = _G.launch and launch.DownloadPage and launch.subScripts
        if not ready and ctx.updateFrames < FORCE_FRAMES then
            return
        end
        ctx.updateChecked = true
        performCheck(ctx, function(ok, message)
            log("%s", message)
        end)
    end

    --[[
        更新機能を初期化し、設定画面から使う操作をctxへ登録する。
    ]]--
    function Update.install(ctx)
        -- テストや派生配布がctx側で取得元を差し替えられるようにする。
        ctx.updateBase = ctx.updateBase or UPDATE_BASE
        ctx.releasePage = ctx.releasePage or RELEASE_PAGE
        ctx.updateConfigured = Format ~= nil
            and ctx.updateBase:sub(1, 8) == "https://"
        ctx.updateFrames = 0
        ctx.updateChecked = false
        ctx.updateState = loadState()
        ctx.enabled = ctx.updateState.translation
        ctx.itemImportEnabled = ctx.updateState.itemimport
        if _G.JpState then
            _G.JpState.enabled = ctx.enabled
            _G.JpState.itemImportEnabled = ctx.itemImportEnabled
        end
        applyLocalPackage(ctx)
        if ctx.updateState.version and not ctx.dictVersion then
            ctx.updateState.version = nil
        end

        ctx.setUpdateAuto = function(state)
            ctx.updateState.auto = not not state
            saveState(ctx)
        end
        ctx.savePreferences = function()
            ctx.updateState.translation = ctx.enabled
            ctx.updateState.itemimport = ctx.itemImportEnabled
            saveState(ctx)
        end
        ctx.checkDictUpdate = function(callback)
            if not Format then
                callback(false, "JPUpdateFormat.lua が読み込めません")
                return
            end
            if not ctx.updateConfigured then
                callback(false, "更新元URLが未設定です (JPHookUpdate.lua の UPDATE_BASE)")
                return
            end
            performCheck(ctx, callback)
        end

        -- 描画フックが毎フレーム呼ぶ既存のポーリングへ相乗りする。
        local basePoll = ctx.pollMenuKey
        ctx.pollMenuKey = function()
            basePoll()
            Update.poll(ctx)
        end
        return true
    end
end

return install
