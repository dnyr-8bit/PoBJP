--[[
    Ctrl+J設定画面、辞書再読込、未翻訳ログを管理する。
]]--

--[[
    UIコンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local UI = JpHook.UI

    --[[
        UI辞書を再読込し、関連するキャッシュを破棄する。
    ]]--
    local function reloadDictionary(ctx)
        local ok, dictionary, err = JpHook.tryLoadModule("JPDict", "table")
        if not ok then
            return false, err
        end

        JpHook.Dict.applyUi(ctx, dictionary)
        if _G.JpTranslateReload then
            _G.JpTranslateReload(dictionary)
        end
        if _G.JpResetReverse then
            _G.JpResetReverse()
        end
        ctx.clearLayoutCache()
        return true, JpHook.countKeys(ctx.exact)
    end

    --[[
        バックアップを復元し、日本語化で追加したファイルを削除する。
    ]]--
    local function uninstall()
        local restored, failed = 0, {}
        for _, relativePath in ipairs(JpHook.Constants.UNINSTALL_TARGETS) do
            local backup = io.open(relativePath .. ".jpbak", "rb")
            local current = io.open(relativePath, "rb")
            local patched = false
            if current then
                patched = current:read("*a"):find("-- JP-HOOK", 1, true) ~= nil
                current:close()
            end
            if backup and not patched then
                -- PoB本体の更新で公式版に置き換わっている。古い版へ戻さない。
                backup:close()
                os.remove(relativePath .. ".jpbak")
            elseif backup then
                local content = backup:read("*a")
                backup:close()
                local output = io.open(relativePath, "wb")
                if output then
                    output:write(content)
                    output:close()
                    os.remove(relativePath .. ".jpbak")
                    restored = restored + 1
                else
                    failed[#failed + 1] = relativePath
                end
            end
        end
        for _, file in ipairs(JpHook.Constants.JP_FILES) do
            os.remove(file)
        end
        return restored, failed
    end

    --[[
        日本語化設定のポップアップを開く処理を登録する。
    ]]--
    local function createMenu(ctx)
        ctx.menuOpen = false
        ctx.openJPMenu = function()
            if not (main and main.OpenPopup and _G.new) then
                return
            end
            ctx.menuOpen = true
            local controls = {}
            controls.ver = new("LabelControl", nil, {0, 20, 0, 16},
                "^7pob-jp-hook v" .. ctx.version)
            controls.dictVer = new("LabelControl", nil, {0, 38, 0, 14},
                "^7辞書: " .. (ctx.dictVersion
                    and (ctx.dictVersion .. " (自動更新版)") or "EXE同梱版"))
            local shift = 0
            if ctx.exeUpdateVersion then
                shift = 25
                controls.getExe = new("ButtonControl", nil, {0, 58, 200, 20},
                    "^2本体 v" .. ctx.exeUpdateVersion .. " を入手", function()
                        if _G.OpenURL and ctx.releasePage then
                            OpenURL(ctx.releasePage)
                        end
                    end)
            end
            -- ラベルとチェックボックスを合わせた行全体が中央に見えるよう、
            -- ラベル幅に応じてチェックボックスのX座標を個別に調整する。
            controls.enable = new("CheckBoxControl", nil, {47, 60 + shift, 18},
                "表示を日本語化:", function(state) _G.JpSetEnabled(state) end,
                nil, ctx.enabled)
            controls.itemImport = new("CheckBoxControl", nil, {77, 83 + shift, 18},
                "日本語アイテムをインポート:", function(state)
                    _G.JpSetItemImportEnabled(state)
                end, nil, ctx.itemImportEnabled)
            controls.autoUpdate = new("CheckBoxControl", nil, {76, 106 + shift, 18},
                "起動時に辞書を自動更新:", function(state)
                    if ctx.setUpdateAuto then ctx.setUpdateAuto(state) end
                end, nil, ctx.updateState and ctx.updateState.auto or false)
            controls.checkUpdate = new("ButtonControl", nil, {0, 129 + shift, 200, 20},
                "辞書の更新を今すぐ確認", function()
                    if not ctx.checkDictUpdate then
                        main:OpenMessagePopup("辞書の更新", "更新機能を初期化できていません。")
                        return
                    end
                    ctx.checkDictUpdate(function(ok, message)
                        main:OpenMessagePopup("辞書の更新", message
                            .. (ok and "" or "\n同梱辞書を継続して使用します。"))
                    end)
                end)
            controls.reload = new("ButtonControl", nil, {0, 154 + shift, 200, 20},
                "辞書を再読み込み (訳の反映)", function()
                    local ok, info = ctx.reloadDict()
                    main:OpenMessagePopup("日本語化設定", ok
                        and ("辞書を再読み込みしました (exact " .. info .. " キー)")
                        or ("再読み込みに失敗: " .. info))
                end)
            controls.misses = new("ButtonControl", nil, {0, 179 + shift, 200, 20},
                "未翻訳ログをクリップボードへ", function()
                    local list = _G.JpCollectMisses and _G.JpCollectMisses() or {}
                    if #list == 0 then
                        main:OpenMessagePopup("日本語化設定",
                            "記録された未翻訳セグメントはありません。\n" ..
                            "(このボタンを押した時点から記録が始まります。\n" ..
                            "英語のまま表示される画面を開いてから、もう一度押してください)")
                    else
                        Copy(table.concat(list, "\n"))
                        main:OpenMessagePopup("日本語化設定",
                            #list .. " 件の未翻訳セグメントをコピーしました。\n" ..
                            "JPDict.lua の exact に追記してください。")
                    end
                end)
            controls.uninstall = new("ButtonControl", nil, {0, 209 + shift, 200, 20},
                "^1日本語化をアンインストール", function()
                    main:OpenConfirmPopup("確認",
                        "日本語化を完全に解除します。\n" ..
                        "バックアップから本体ファイルを復元し、翻訳ファイルを削除します。\n" ..
                        "実行後は PoB を再起動してください。", "実行", function()
                            local restored, failed = ctx.uninstallSelf()
                            main:OpenMessagePopup("アンインストール",
                                restored .. " ファイルを復元しました。PoB を再起動してください。" ..
                                (#failed > 0 and ("\n復元失敗: " .. table.concat(failed, ", ")) or ""))
                        end)
                end)
            controls.close = new("ButtonControl", nil, {0, 239 + shift, 80, 20}, "閉じる",
                function()
                    ctx.menuOpen = false
                    main:ClosePopup()
                end)
            main:OpenPopup(320, 274 + shift, "日本語化設定 (Ctrl+J)", controls,
                nil, nil, "close")
        end
        return true
    end

    --[[
        設定画面のキー操作と未翻訳ログの収集処理を登録する。
    ]]--
    local function installInteractionHooks(ctx)
        ctx.menuKeyWasDown = false
        local missLog, missSeen, missActive = {}, {}, false

        --[[
            収集済みの未翻訳文字列を返し、収集領域を初期化する。
        ]]--
        function _G.JpCollectMisses()
            if not missActive then
                missActive = true
                return {}
            end
            local collected = missLog
            missLog, missSeen = {}, {}
            return collected
        end

        ctx.logMiss = function(segment)
            if missActive and not missSeen[segment] and segment:find("%a%a") then
                missSeen[segment] = true
                missLog[#missLog + 1] = segment
            end
        end
        _G.JpRecordMiss = function(segment) ctx.logMiss(segment) end

        ctx.pollMenuKey = function()
            if not _G.IsKeyDown then
                return
            end
            local down = IsKeyDown("CTRL") and IsKeyDown("j")
            if down and not ctx.menuKeyWasDown and not ctx.menuOpen then
                local ok, err = pcall(ctx.openJPMenu)
                if not ok and _G.ConPrintf then
                    ConPrintf("JPHook menu error: %s", tostring(err))
                end
            end
            ctx.menuKeyWasDown = down
        end
        return true
    end

    --[[
        設定画面と操作フックを初期化する。
    ]]--
    function UI.install(ctx)
        ctx.reloadDict = function()
            return reloadDictionary(ctx)
        end
        ctx.uninstallSelf = uninstall
        createMenu(ctx)
        installInteractionHooks(ctx)
        return true
    end
end

return install
