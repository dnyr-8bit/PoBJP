--[[
    日本語クライアントのアイテムテキストをPoBが解釈できる英語へ戻す。
]]--

local state = _G.JpState
if not state then
    return
end

local exact = state.exact
local gameExact, statmap = state.gameExact, state.statmap
local revName, revStat
local normalizeNums = _G.JpNormalizeNums

--[[
    日本語から英語へ戻す名前辞書とMod辞書を構築する。
]]--
local function buildReverse()
    revName = {}
    if gameExact then
        for en, ja in pairs(gameExact) do
            if ja ~= en and revName[ja] == nil then
                revName[ja] = en
            end
        end
    end
    -- UI辞書 (JPDict) も逆引き対象にする (Corrupted等の単独キーワード補完)
    for en, ja in pairs(exact) do
        if ja ~= en and revName[ja] == nil then
            revName[ja] = en
        end
    end
    revStat = {}
    if statmap then
        for enNorm, jaTpl in pairs(statmap) do
            if jaTpl ~= enNorm then
                -- jaTpl を完全正規化する: マーカー (#N / #) もリテラル数値
                -- (「憤怒10スタックごと」等の固定数) も "#" に潰す。
                -- 貼り付け行は normalizeNums で全数値が "#" になるため、
                -- キーも同じ形にしないと一致しない。slots で各 "#" が
                -- 「英語側の何番目の値か (数値)」または「リテラル (false)」
                -- かを記録し、復元時にリテラル分の値を読み飛ばす。
                local slots = {}
                local seq = 0
                local out = {}
                local pos = 1
                local len = #jaTpl
                while pos <= len do
                    local m1s, m1e, md = jaTpl:find("#(%d?)", pos)
                    local m2s, m2e = jaTpl:find("[%-%+]?%d+%.?%d*", pos)
                    -- マーカーの数字部分をリテラル数値と誤認しないよう、
                    -- マーカーが先 (または同位置) ならマーカー優先
                    local s, e, isMarker
                    if m1s and (not m2s or m1s <= m2s) then
                        s, e, isMarker = m1s, m1e, true
                    elseif m2s then
                        s, e, isMarker = m2s, m2e, false
                    end
                    if not s then
                        out[#out + 1] = jaTpl:sub(pos)
                        break
                    end
                    if s > pos then
                        out[#out + 1] = jaTpl:sub(pos, s - 1)
                    end
                    out[#out + 1] = "#"
                    if isMarker then
                        seq = seq + 1
                        slots[#slots + 1] = (md ~= "" and tonumber(md)) or seq
                    else
                        slots[#slots + 1] = false -- リテラル数値: 復元時は読み飛ばす
                    end
                    pos = e + 1
                end
                local key = table.concat(out)
                -- 同じ正規化JAキーに複数のENテンプレート (生キーと正規化
                -- ツイン) が潰れる。復元は「ENの # をプレースホルダ序数で
                -- 埋める」方式なので、ENの # 数がプレースホルダ数と一致
                -- するものを優先する (ツインは固定数値も # 化されていて
                -- 数が合わず、"#" が残ってしまう)
                local phCount = 0
                for _, s in ipairs(slots) do
                    if s then
                        phCount = phCount + 1
                    end
                end
                local enHashes = 0
                for _ in enNorm:gmatch("#") do
                    enHashes = enHashes + 1
                end
                local prev = revStat[key]
                if prev == nil or (not prev.matched and enHashes == phCount) then
                    revStat[key] = { en = enNorm, slots = slots, matched = (enHashes == phCount) }
                end
            end
        end
    end
end

-- 日本語クライアントのヘッダーラベルを英語へ戻す辞書。
local HEADER_MAP = {
    ["レアリティ"] = "Rarity",
    ["アイテムクラス"] = "Item Class",
    ["アイテムレベル"] = "Item Level",
    ["レベル"] = "Level",
    ["品質"] = "Quality",
    ["ソケット"] = "Sockets",
    ["要求"] = "Requirements",
    ["装備要求"] = "Requirements",   -- 日本語クライアントの実表記
    ["装備要求値"] = "Requirements",
    ["要求値"] = "Requirements",
    ["筋力"] = "Str",
    ["器用"] = "Dex",
    ["器用さ"] = "Dex",
    ["知性"] = "Int",
    ["物理ダメージ"] = "Physical Damage",
    ["元素ダメージ"] = "Elemental Damage",
    ["混沌ダメージ"] = "Chaos Damage",
    ["クリティカル率"] = "Critical Strike Chance",
    ["クリティカルヒット率"] = "Critical Strike Chance",
    ["秒間アタック回数"] = "Attacks per Second",
    ["武器範囲"] = "Weapon Range",
    ["アーマー"] = "Armour",
    ["回避力"] = "Evasion Rating",
    ["回避"] = "Evasion Rating",
    ["エナジーシールド"] = "Energy Shield",
    ["ウォード"] = "Ward",
    ["ブロック率"] = "Chance to Block",
    ["スタック数"] = "Stack Size",
    ["マップティア"] = "Map Tier",
    ["アイテム数量"] = "Item Quantity",
    ["アイテムレアリティ"] = "Item Rarity",
    ["モンスター群れサイズ"] = "Monster Pack Size",
    ["制限"] = "Limited to",
    ["半径"] = "Radius",
    ["メモ"] = "Note",
    ["備考"] = "Note",
}
-- アイテムのレアリティをPoB内部表記へ戻す辞書。
local RARITY_MAP = {
    ["ノーマル"] = "NORMAL",
    ["マジック"] = "MAGIC",
    ["レア"] = "RARE",
    ["ユニーク"] = "UNIQUE",
    ["レリック"] = "RELIC",
    ["通貨"] = "CURRENCY",
    ["カレンシー"] = "CURRENCY",
    ["ジェム"] = "GEM",
}
-- 単独行として現れるアイテム属性を英語へ戻す辞書。
local STANDALONE_MAP = {
    ["コラプト状態"] = "Corrupted",
    ["コラプト"] = "Corrupted",
    ["未鑑定"] = "Unidentified",
    ["ミラー状態"] = "Mirrored",
    ["ミラード"] = "Mirrored",
    ["分割"] = "Split",
    ["スプリット"] = "Split",
    ["要求:"] = "Requirements:",
    -- 値が空のヘッダ行 ("装備要求:" だけの行)。ここで拾い損ねると
    -- PoB が Mod 行として解釈し「(PoBでは未対応)」の赤字になる
    ["装備要求:"] = "Requirements:",
    ["装備要求値:"] = "Requirements:",
    ["要求値:"] = "Requirements:",
    ["フラクチャーアイテム"] = "Fractured Item",
    ["シンセシスアイテム"] = "Synthesised Item",
    ["シェイパーアイテム"] = "Shaper Item",
    ["エルダーアイテム"] = "Elder Item",
    ["クルセイダーアイテム"] = "Crusader Item",
    ["リディーマーアイテム"] = "Redeemer Item",
    ["ハンターアイテム"] = "Hunter Item",
    ["ウォーロードアイテム"] = "Warlord Item",
    ["ヴェールプレフィックス"] = "Veiled Prefix",
    ["ヴェールサフィックス"] = "Veiled Suffix",
}

--[[
    日本語アイテムテキストの一行を英語へ戻す。
]]--
local function convertLineJA(line)
    if line == "" or not line:find("[\128-\255]") then
        return line -- 区切り線・英語行・タグ行はそのまま
    end
    local lead2, body, trail2 = line:match("^(%s*)(.-)(%s*)$")
    local hit = STANDALONE_MAP[body] or (revName and revName[body])
    if hit then
        return lead2 .. hit .. trail2
    end
    -- 全角コロンを文字クラスに入れるとバイト単位で誤マッチする。
    local label, rest = body:match("^([^:]-)%s*:%s*(.*)$")
    if not (label and HEADER_MAP[label]) then
        local l2, r2 = body:match("^(.-)%s*：%s*(.*)$")
        if l2 and HEADER_MAP[l2] then
            label, rest = l2, r2
        end
    end
    if label and HEADER_MAP[label] then
        local enLabel = HEADER_MAP[label]
        if enLabel == "Rarity" then
            rest = RARITY_MAP[rest] or rest
        elseif enLabel == "Requirements" and rest ~= "" then
            -- 1行形式 "要求: レベル 70, 155 知性" に対応
            rest = rest:gsub("レベル", "Level"):gsub("筋力", "Str")
                :gsub("器用さ", "Dex"):gsub("器用", "Dex"):gsub("知性", "Int")
        elseif rest ~= "" then
            rest = rest:gsub("%(増強%)", "(augmented)")
            if revName and revName[rest] then
                rest = revName[rest]
            end
        end
        if rest == "" then
            return lead2 .. enLabel .. ":" .. trail2
        end
        return lead2 .. enLabel .. ": " .. rest .. trail2
    end
    -- Mod文は末尾の英字タグを分離してから逆引きする。
    if revStat then
        local bodyMod, tag = body:match("^(.-)%s+(%([%a%s]+%))$")
        bodyMod = bodyMod or body
        if bodyMod ~= "" then
            local norm, caps = normalizeNums(bodyMod)
            local rev = revStat[norm]
            if rev and #caps == #rev.slots then
                -- 値をEN側の出現順に並べ替えてから代入 (リテラル分は捨てる)
                local enCaps = {}
                for k, cap in ipairs(caps) do
                    local slot = rev.slots[k]
                    if slot then
                        enCaps[slot] = cap
                    end
                end
                local i = 0
                local en = rev.en:gsub("#", function()
                    i = i + 1
                    return enCaps[i] or "#"
                end)
                if tag then
                    en = en .. " " .. tag
                end
                return lead2 .. en .. trail2
            end
            -- statmap にヒットしない Mod文 (JPDict に手動登録したもの等) は
            -- 名前辞書の逆引きも試す
            local byName = revName and revName[bodyMod]
            if byName then
                return lead2 .. byName .. (tag and (" " .. tag) or "") .. trail2
            end
        end
    end
    return line
end

--[[
    マジックまたはノーマルの名前行から最長の日本語ベース名を探す。
]]--
local function findBaseInName(nameLine)
    if not revName then
        return nil
    end
    local best, bestEn
    for ja, en in pairs(revName) do
        if #ja > (best and #best or 2) and nameLine:find(ja, 1, true) then
            best, bestEn = ja, en
        end
    end
    return bestEn
end

--[[
    日本語アイテムテキスト全体をPoBの取込形式へ変換する。
]]--
function _G.JpConvertItemJa(text)
    if not revName then
        buildReverse()
    end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        lines[#lines + 1] = line
    end
    local out = {}
    local rarity
    local rarityIdx
    for i, line in ipairs(lines) do
        local conv = convertLineJA(line)
        if not rarity then
            local r = conv:match("^Rarity: (%a+)")
            if r then
                rarity = r
                rarityIdx = i
            end
        end
        out[i] = conv
    end
    -- NORMAL/MAGIC は名前行の中にベース名が埋まっている (接辞名+ベース名)。
    -- 逆引きできる最長のベース名に置き換える (接辞名は表示専用なので落とす)。
    if (rarity == "NORMAL" or rarity == "MAGIC") and rarityIdx then
        local nameIdx = rarityIdx + 1
        local nm = out[nameIdx]
        if nm and nm:find("[\128-\255]") then
            local en = findBaseInName(nm)
            if en then
                out[nameIdx] = en
            end
        end
    end
    return table.concat(out, "\n")
end

-- 日本語アイテムテキストが貼り付けられた場合だけ逆変換する。
do
    local origPaste = _G.Paste
    if type(origPaste) == "function" then
        _G.Paste = function(...)
            local text = origPaste(...)
            local hasJapaneseHeader = type(text) == "string" and
                (text:find("レアリティ:", 1, true)
                    or text:find("レアリティ：", 1, true)
                    or text:find("アイテムクラス:", 1, true)
                    or text:find("アイテムクラス：", 1, true))
            if state.itemImportEnabled and hasJapaneseHeader then
                local okC, res = pcall(_G.JpConvertItemJa, text)
                if okC and type(res) == "string" then
                    return res
                end
            end
            return text
        end
    end
end

--[[
    逆引き辞書を破棄し、次回使用時に再構築させる。
]]--
function _G.JpResetReverse()
    revName, revStat = nil, nil
    exact = state.exact
    gameExact, statmap = state.gameExact, state.statmap
end
