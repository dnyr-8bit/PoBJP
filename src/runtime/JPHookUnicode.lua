--[[
    UTF-8ライブラリとPoBのUnicode描画設定を初期化する。
]]--

--[[
    Unicodeコンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local Unicode = JpHook.Unicode

    --[[
        UTF-8ライブラリを必要な場合だけ読み込む。
    ]]--
    local function loadUtf8(ctx)
        if type(_G.utf8) == "table" then
            return true
        end
        local ok, utf8 = pcall(require, "lua-utf8")
        if ok and type(utf8) == "table" then
            _G.utf8 = utf8
            ctx.utf8ReqErr = nil
            return true
        end
        ctx.utf8ReqErr = tostring(utf8)
        return false
    end

    --[[
        Unicodeの遅延有効化処理を実行コンテキストへ登録する。
    ]]--
    function Unicode.initialize(ctx)
        loadUtf8(ctx)
        ctx.unicodeFixed = false
        ctx.fixUnicode = function()
            loadUtf8(ctx)
            if type(_G.utf8) == "table" and _G.main and not _G.main.unicode then
                _G.main.unicode = true
                if _G.ConPrintf then
                    ConPrintf("JPHook: main.unicode を遅延有効化しました")
                end
            end
        end
    end
end

return install
