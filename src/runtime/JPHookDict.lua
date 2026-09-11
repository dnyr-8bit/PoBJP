--[[
    翻訳辞書と翻訳パイプラインを読み込む。
]]--

-- PoBのメタ情報に使用するラベル辞書。
local META_LABELS = {
    ["Variant"] = "バリアント",
    ["Selected Variant"] = "選択中のバリアント",
    ["Selected Alt Variant"] = "選択中の代替バリアント",
    ["Source"] = "入手元",
    ["Exclusive to"] = "専用",
    ["Limited to"] = "装備上限",
    ["Requires"] = "要求",
    ["Requires Level"] = "要求レベル",
    ["Implicits"] = "インプリシット",
    ["League"] = "リーグ",
    ["Upgrade"] = "アップグレード",
    ["Radius"] = "半径",
}

--[[
    辞書コンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local Dict = JpHook.Dict

    --[[
        UI辞書を実行コンテキストと公開状態へ反映する。
    ]]--
    function Dict.applyUi(ctx, dict)
        ctx.exact = dict.exact or {}
        ctx.patterns = dict.patterns or {}
        ctx.preferManual = dict.preferManual or {}

        local state = _G.JpState
        if state then
            state.exact = ctx.exact
            state.patterns = ctx.patterns
            state.preferManual = ctx.preferManual
        end
    end

    --[[
        ゲームデータ辞書を実行コンテキストと公開状態へ反映する。
    ]]--
    function Dict.applyGame(ctx, game)
        ctx.gameExact = game.exact or {}
        ctx.statmap = game.statmap or {}
        local state = _G.JpState
        if state then
            state.gameExact = ctx.gameExact
            state.statmap = ctx.statmap
            state.gameError = nil
        end
    end

    --[[
        レア名語彙を実行コンテキストと公開状態へ反映する。
    ]]--
    function Dict.applyWords(ctx, words)
        ctx.wordsPrefix = words.prefix or {}
        ctx.wordsSuffix = words.suffix or {}
        local state = _G.JpState
        if state then
            state.wordsPrefix = ctx.wordsPrefix
            state.wordsSuffix = ctx.wordsSuffix
        end
    end

    --[[
        必須のUI辞書を読み込む。
    ]]--
    local function loadUi(ctx)
        local ok, dict, err = JpHook.tryLoadModule("JPDict", "table")
        if not ok then
            if _G.ConPrintf then
                ConPrintf("JPHook: JPDict.lua の読み込みに失敗: %s", err)
            end
            return false
        end
        Dict.applyUi(ctx, dict)
        ctx.metaLabels = META_LABELS
        return true
    end

    --[[
        自動生成辞書とレア名辞書を、存在する場合だけ読み込む。
    ]]--
    local function loadOptionalDictionaries(ctx)
        local ok, game, err = JpHook.tryLoadModule("JPGameDict", "table")
        if ok then
            ctx.gameExact = game.exact
            ctx.statmap = game.statmap
        else
            ctx.gameError = err
        end

        local wordsOk, words = JpHook.tryLoadModule("JPWords", "table")
        if wordsOk then
            ctx.wordsPrefix = words.prefix
            ctx.wordsSuffix = words.suffix
        end
    end

    --[[
        翻訳処理から参照する状態をグローバルへ公開する。
    ]]--
    local function publishState(ctx, enabled)
        _G.JpState = {
            enabled = enabled,
            itemImportEnabled = ctx.itemImportEnabled,
            exact = ctx.exact,
            patterns = ctx.patterns,
            preferManual = ctx.preferManual,
            gameExact = ctx.gameExact,
            statmap = ctx.statmap,
            wordsPrefix = ctx.wordsPrefix,
            wordsSuffix = ctx.wordsSuffix,
            gameError = ctx.gameError,
            metaLabels = ctx.metaLabels,
        }
    end

    --[[
        翻訳または逆変換パイプラインを読み込む。
    ]]--
    local function loadPipeline(name, ctx, errorField)
        local ok, _, err = JpHook.tryLoadModule(name)
        if ok then
            return true
        end
        ctx[errorField] = err
        if _G.ConPrintf then
            ConPrintf("JPHook: %s.lua の読み込みに失敗: %s", name, err)
        end
        return false
    end

    --[[
        すべての辞書を読み込み、翻訳処理を起動する。
    ]]--
    function Dict.initialize(ctx, enabled)
        if not loadUi(ctx) then
            return false
        end
        loadOptionalDictionaries(ctx)
        publishState(ctx, enabled)

        if not loadPipeline("JPTranslate", ctx, "translateError") then
            _G.JpTranslate = function(text)
                return text
            end
        end
        loadPipeline("JPReverse", ctx, "reverseError")
        return true
    end
end

return install
