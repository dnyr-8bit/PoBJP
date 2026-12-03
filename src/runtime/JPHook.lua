--[[
    Path of Buildingの日本語化フックを初期化する。
]]--

local JpHook = {
    Dict = {},
    Unicode = {},
    Font = {},
    Draw = {},
    UI = {},
    Update = {},
    PoBUpdate = {},
    Diagnostics = {},
    Constants = {
        -- 日本語化の解除時にバックアップから復元するファイル。
        UNINSTALL_TARGETS = {
            "Launch.lua",
            "UpdateCheck.lua",
            "Modules/Main.lua",
            "Classes/EditControl.lua",
            "Modules/Common.lua",
        },
        -- 日本語化の解除時に削除する追加ファイル。
        JP_FILES = {
            "JPHook.lua",
            "JPHookDict.lua",
            "JPHookUnicode.lua",
            "JPHookFont.lua",
            "JPHookDraw.lua",
            "JPHookUI.lua",
            "JPHookDiagnostics.lua",
            "JPHookUpdate.lua",
            "JPHookPoBUpdate.lua",
            "JPPatchDefs.lua",
            "JPUpdateFormat.lua",
            "JPDict.lua",
            "JPGameDict.lua",
            "JPWords.lua",
            "JPTranslate.lua",
            "JPReverse.lua",
            "JPGlyphs.lua",
            "charset.txt",
            "JPFont.png",
            "JPFont_10.png",
            "JPFont_12.png",
            "JPFont_14.png",
            "JPFont_16.png",
            "JPFont_17.png",
            "JPFont_18.png",
            "JPFont_20.png",
            "JPFont_21.png",
            "JPFont_22.png",
            "JPFont_24.png",
            "JPFont_27.png",
            "PoBJPDictionary.dat",
            "PoBJPDictionary.dat.tmp",
            "PoBJPDictionary.dat.bak",
            "PoBJPDictionary.state",
            "PoBJPDictionary.state.tmp",
            "PoBJPDictionary.state.bak",
        },
    },
}

-- 起動時に登録するコンポーネント。依存順を保つこと。
local COMPONENTS = {
    "JPHookDict",
    "JPHookUnicode",
    "JPHookFont",
    "JPHookDraw",
    "JPHookUI",
    "JPHookDiagnostics",
    "JPHookUpdate",
    "JPHookPoBUpdate",
}

--[[
    モジュールを読み込み、必要なら戻り値の型を検証する。
]]--
function JpHook.tryLoadModule(name, expectedType)
    local ok, value = pcall(LoadModule, name)
    if not ok then
        return false, nil, tostring(value)
    end
    if expectedType and type(value) ~= expectedType then
        return false, nil, "expected " .. expectedType .. ", got " .. type(value)
    end
    return true, value
end

--[[
    配列以外のテーブルにも使用できる要素数を返す。
]]--
function JpHook.countKeys(value)
    local count = 0
    for _ in pairs(value or {}) do
        count = count + 1
    end
    return count
end

--[[
    PoBのコンソールが利用可能な場合だけエラーを出力する。
]]--
local function logError(format, ...)
    if _G.ConPrintf then
        ConPrintf("JPHook: " .. format, ...)
    end
end

--[[
    コンポーネントを読み込み、共有名前空間へ登録する。
]]--
local function loadComponents()
    for _, name in ipairs(COMPONENTS) do
        local ok, install, err = JpHook.tryLoadModule(name, "function")
        if not ok then
            logError("%s.lua の読み込みに失敗: %s", name, err)
            return false
        end

        local installed, installErr = pcall(install, JpHook)
        if not installed then
            logError("%s.lua の登録に失敗: %s", name, tostring(installErr))
            return false
        end
    end
    return true
end

--[[
    初期化後に必要な公開APIが登録されたことを検証する。
]]--
local function verifyRuntime(ctx)
    local required = {
        { "JpState", _G.JpState, "table" },
        { "JpTranslate", _G.JpTranslate, "function" },
        { "JpSetEnabled", _G.JpSetEnabled, "function" },
        { "JpSetItemImportEnabled", _G.JpSetItemImportEnabled, "function" },
        { "JpStatus", _G.JpStatus, "function" },
    }
    for _, api in ipairs(required) do
        local actual = type(api[2])
        if actual ~= api[3] then
            logError("%s: expected %s, got %s", api[1], api[3], actual)
            return false
        end
    end

    ctx.state = _G.JpState
    ctx.translate = _G.JpTranslate
    ctx.setEnabled = _G.JpSetEnabled
    ctx.status = _G.JpStatus
    return true
end

--[[
    日本語化に必要な辞書、描画フック、設定画面を順番に初期化する。
]]--
local function initialize()
    if _G.JpHookInstalled then
        return true
    end
    if not loadComponents() then
        return false
    end
    -- 翻訳の初期化に失敗しても本体更新時の再適用だけは有効にする。
    local pobUpdateOk, pobUpdateErr = pcall(JpHook.PoBUpdate.install)
    if not pobUpdateOk then
        logError("PoB本体更新フックの登録に失敗: %s", tostring(pobUpdateErr))
    end

    local ctx = {
        version = "1.2.0",
        installed = false,
        enabled = true,
        itemImportEnabled = true,
        pollMenuKey = function() end,
        logMiss = function() end,
    }

    --[[
        表示翻訳の状態を変更し、設定ファイルへ保存する。
    ]]--
    _G.JpSetEnabled = function(state)
        ctx.enabled = not not state
        if _G.JpState then
            _G.JpState.enabled = ctx.enabled
        end
        if ctx.savePreferences then
            ctx.savePreferences()
        end
        if _G.ConPrintf then
            ConPrintf("JPHook: %s", ctx.enabled and "enabled" or "disabled")
        end
    end

    --[[
        日本語アイテムの貼り付け変換を表示翻訳とは独立して切り替える。
    ]]--
    _G.JpSetItemImportEnabled = function(state)
        ctx.itemImportEnabled = not not state
        if _G.JpState then
            _G.JpState.itemImportEnabled = ctx.itemImportEnabled
        end
        if ctx.savePreferences then
            ctx.savePreferences()
        end
        if _G.ConPrintf then
            ConPrintf("JPHook item import: %s",
                ctx.itemImportEnabled and "enabled" or "disabled")
        end
    end

    if not JpHook.Dict.initialize(ctx, ctx.enabled) then
        return false
    end
    JpHook.Unicode.initialize(ctx)
    JpHook.Font.initialize(ctx)
    if not JpHook.Draw.initialize(ctx) then
        return false
    end
    if not JpHook.UI.install(ctx) then
        return false
    end
    if not JpHook.Update.install(ctx) then
        return false
    end
    JpHook.Diagnostics.register(ctx)

    if not verifyRuntime(ctx) then
        return false
    end
    ctx.installed = true
    _G.JpHookInstalled = true
    return true
end

return initialize()
