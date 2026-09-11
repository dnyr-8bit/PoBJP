--[[
    日本語化の状態表示とインストール診断を提供する。
]]--

--[[
    診断コンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local Diagnostics = JpHook.Diagnostics

    --[[
        診断用の公開関数と起動ログを登録する。
    ]]--
    function Diagnostics.register(ctx)
        --[[
            読み込まれたフォントフェイスを表示用文字列にする。
        ]]--
        local function faceList()
            if not ctx.faces then
                return "なし"
            end
            local parts = {}
            for _, face in ipairs(ctx.faces) do
                parts[#parts + 1] = tostring(face.size) .. (face.img == false and "px(!)" or "px")
            end
            return table.concat(parts, "/")
        end

        --[[
            対象ファイルへ日本語化パッチが適用されているか調べる。
        ]]--
        local function patchStatus(path)
            local file = io.open(path, "r")
            if not file then
                return "確認不可"
            end
            local content = file:read("*a")
            file:close()
            if content:find("_G.JpTranslate", 1, true)
                or content:find("_G.JP_Translate", 1, true) then
                return "適用済み (v2)"
            elseif content:find("JP-HOOK", 1, true) then
                return "旧版 — ApplyTranslate.bat を再実行してください"
            end
            return "未適用! — ApplyTranslate.bat を再実行してください"
        end

        --[[
            現在の辞書、フォント、Unicode、パッチ状態を返す。
        ]]--
        function _G.JpStatus()
            local unicode = "_G.utf8=" .. type(_G.utf8)
                .. ", main.unicode=" .. tostring(_G.main and _G.main.unicode)
            if ctx.utf8ReqErr then
                unicode = unicode .. ", require失敗: " .. ctx.utf8ReqErr
            end
            local gameStatus = "読込失敗: " .. tostring(ctx.gameError)
            if ctx.gameExact then
                gameStatus = JpHook.countKeys(ctx.gameExact) .. " names / "
                    .. JpHook.countKeys(ctx.statmap) .. " stats"
            end
            local rareStatus = "なし"
            if ctx.wordsPrefix then
                rareStatus = JpHook.countKeys(ctx.wordsPrefix) .. " prefixes / "
                    .. JpHook.countKeys(ctx.wordsSuffix) .. " suffixes"
            end

            local lines = {
                "JPHook v" .. ctx.version .. (ctx.enabled and " (enabled)" or " (DISABLED)"),
                "  日本語アイテム取込: " .. (ctx.itemImportEnabled and "有効" or "無効"),
                "  UI辞書       : " .. JpHook.countKeys(ctx.exact) .. " entries",
                "  ゲーム辞書   : " .. gameStatus,
                "  レア名辞書   : " .. rareStatus,
                "  グリフ       : " .. JpHook.countKeys(ctx.baseGlyphs) .. " / フェイス " .. faceList(),
                "  ユニコード   : " .. unicode,
                "  ECパッチ     : " .. patchStatus("Classes/EditControl.lua"),
                "  Commonパッチ : " .. patchStatus("Modules/Common.lua"),
            }
            local message = table.concat(lines, "\n")
            if _G.ConPrintf then
                ConPrintf("%s", message)
            end
            return message
        end

        if _G.ConPrintf then
            local gameCount = ctx.gameExact
                and tostring(JpHook.countKeys(ctx.gameExact))
                or ("FAILED(" .. tostring(ctx.gameError) .. ")")
            ConPrintf("JPHook v%s: dict=%d, game=%s, glyphs=%d, faces=%s",
                ctx.version, JpHook.countKeys(ctx.exact),
                gameCount,
                JpHook.countKeys(ctx.baseGlyphs), faceList())
        end
        return true
    end
end

return install
