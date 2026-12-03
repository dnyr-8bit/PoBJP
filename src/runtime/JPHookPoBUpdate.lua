--[[
    PoB本体のアップデート適用時に日本語化パッチを掛け直す。

    PoB本体の更新は Update/opFile.txt に書かれた「move 新ファイル 配置先」を
    UpdateApply.lua が実行することで行われる。何もしないとパッチ済みの
    Launch.lua などが公式版で上書きされ、フック読込行が消えて日本語化が外れる。

    そこで launch:ApplyUpdate をラップし、移動前のダウンロード済み新ファイルへ
    同じパッチ (JPPatchDefs.lua) を適用しておく。同時に公式版の内容を
    .jpbak へ書き出し、アンインストール時に古い版へ戻らないようにする。
    挿入行は全て JP-HOOK マーカー付きのため、UpdateCheck の整合チェックでは
    除去後に公式版と一致し、偽の更新通知も出ない。

    パッチ処理で問題が起きても本体の更新処理は必ずそのまま続行する。
]]--

-- PoB本体が更新処理で読む操作ファイル。
local OP_FILE = "Update/opFile.txt"

--[[
    PoB本体更新コンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local PoBUpdate = JpHook.PoBUpdate

    --[[
        PoBのコンソールが利用可能な場合だけログを出力する。
    ]]--
    local function log(formatText, ...)
        if _G.ConPrintf then
            ConPrintf("JPHook PoB update: " .. formatText, ...)
        end
    end

    --[[
        ファイル全体を読み込む。存在しない場合はnilを返す。
    ]]--
    local function readFile(path)
        local file = io.open(path, "rb")
        if not file then
            return nil
        end
        local content = file:read("*a")
        file:close()
        return content
    end

    --[[
        ファイル全体を書き込み、成功したかを返す。
    ]]--
    local function writeFile(path, content)
        local file = io.open(path, "wb")
        if not file then
            return false
        end
        local ok = file:write(content)
        file:close()
        return not not ok
    end

    --[[
        インストーラと同じ規約で、リテラル文字列置換を順番に適用する。
        戻り値は置換後の文字列と、必須の置換が見つからなかった件数。
    ]]--
    function PoBUpdate.applyOperations(text, operations)
        local missing = 0
        for _, operation in ipairs(operations or {}) do
            local find, replace = operation.find or "", operation.replace or ""
            if find ~= "" then
                local alreadyApplied = #replace >= #find and text:find(replace, 1, true)
                if not alreadyApplied then
                    local first, last = text:find(find, 1, true)
                    if first then
                        text = text:sub(1, first - 1) .. replace .. text:sub(last + 1)
                    elseif not text:find(replace, 1, true) and not operation.optional then
                        missing = missing + 1
                    end
                end
            end
        end
        return text, missing
    end

    --[[
        配置先パスに対応するパッチ定義を返す。
    ]]--
    function PoBUpdate.findPatch(defs, destination)
        local normalized = destination:gsub("\\", "/")
        for _, patch in ipairs(defs.patches) do
            local suffix = "/" .. patch.path
            if normalized == patch.path or normalized:sub(-#suffix) == suffix then
                return patch
            end
        end
        return nil
    end

    --[[
        更新で配置される新ファイル1件へパッチを適用し、バックアップを更新する。
    ]]--
    local function patchUpdateFile(defs, source, destination, patch)
        local original = readFile(source)
        if not original then
            return false
        end
        local text = original:gsub("\r\n", "\n")
        local patched, missing = PoBUpdate.applyOperations(text, patch.apply)
        local backup = destination .. defs.backupSuffix
        if patched == text then
            -- パッチできない新版では古いバックアップを残さない。
            os.remove(backup)
            log("%s: パッチ対象が見つからないため公式版のまま更新します", patch.path)
            return false
        end
        if not writeFile(backup, original) then
            log("%s: バックアップを書き込めませんでした", patch.path)
            return false
        end
        if not writeFile(source, patched) then
            log("%s: パッチ済みファイルを書き込めませんでした", patch.path)
            return false
        end
        if missing > 0 then
            log("%s: 一部のアンカーが見つかりません (%d件)", patch.path, missing)
        end
        log("%s: 日本語化パッチを再適用", patch.path)
        return true
    end

    --[[
        PoBの更新操作ファイルを読み、対象ファイルへパッチを適用する。
        戻り値はパッチを適用したファイル数。
    ]]--
    function PoBUpdate.prepareUpdate(defs, opFileName)
        local opText = readFile(opFileName or OP_FILE)
        if not opText then
            return 0
        end
        local count = 0
        for line in opText:gmatch("[^\r\n]+") do
            local source, destination = line:match('^move "(.*)" "(.*)"$')
            if source then
                destination = destination:gsub("{space}", " ")
                local patch = PoBUpdate.findPatch(defs, destination)
                if patch and patchUpdateFile(defs, source, destination, patch) then
                    count = count + 1
                end
            end
        end
        return count
    end

    --[[
        launch:ApplyUpdate をラップし、更新適用前にパッチを掛け直す。
    ]]--
    function PoBUpdate.install(ctx)
        if not (_G.launch and type(launch.ApplyUpdate) == "function") then
            return true
        end
        if launch.jpOriginalApplyUpdate then
            return true
        end
        local defsOk, defs = JpHook.tryLoadModule("JPPatchDefs", "table")
        if not defsOk or type(defs.patches) ~= "table" then
            log("JPPatchDefs.lua を読み込めないため本体更新時の再適用を無効化します")
            return true
        end
        local original = launch.ApplyUpdate
        launch.jpOriginalApplyUpdate = original
        launch.ApplyUpdate = function(self, mode, ...)
            local ok, result = pcall(PoBUpdate.prepareUpdate, defs, OP_FILE)
            if not ok then
                log("パッチ再適用に失敗: %s", tostring(result))
            end
            return original(self, mode, ...)
        end
        return true
    end
end

return install
