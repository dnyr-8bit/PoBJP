--[[
    表示文字列の翻訳パイプラインと翻訳キャッシュを提供する。
]]--

local state = _G.JpState
if not state then
    return
end
local exact, patterns = state.exact, state.patterns
local preferManual = state.preferManual or {}
local gameExact, statmap = state.gameExact, state.statmap
local wordsPrefix, wordsSuffix = state.wordsPrefix, state.wordsSuffix
local metaLabels = state.metaLabels
-- 16進数形式の描画色コード。
local ESC_HEX = "%^x%x%x%x%x%x%x"
-- 数値形式の描画色コード。
local ESC_NUM = "%^%d"
-- 数値範囲を検出するLuaパターン。
local PAT_RANGE = "[%-%+]?%(%s*[%-%+]?%d+%.?%d*%s*%-%s*[%-%+]?%d+%.?%d*%s*%)"
-- 単一の数値を検出するLuaパターン。
local PAT_NUM = "[%-%+]?%d+%.?%d*"
-- 数値プレースホルダを検出するLuaパターン。
local PAT_HASH = "[%-%+]?#"
local gameExactLower

--[[
    ゲーム辞書を大文字と小文字を区別せず検索する。
]]--
local function gameExactCI(name)
    if not gameExact then
        return nil
    end
    local hit = gameExact[name]
    if hit then
        return hit
    end
    if not gameExactLower then
        gameExactLower = {}
        for key, value in pairs(gameExact) do
            local lower = key:lower()
            if gameExactLower[lower] == nil then
                gameExactLower[lower] = value
            end
        end
    end
    return gameExactLower[name:lower()]
end

--[[
    文字列中の数値をプレースホルダへ置換し、元の値を返す。
]]--
local function normalizeNums(seg)
    local out = {}
    local caps = {}
    local pos = 1
    local len = #seg
    while pos <= len do
        local s1, e1 = seg:find(PAT_RANGE, pos)
        local s2, e2 = seg:find(PAT_NUM, pos)
        local s3, e3 = seg:find(PAT_HASH, pos)
        local s, e
        -- 最も手前に現れるものを選ぶ (レンジ > 数値 > 生#)
        if s1 and (not s2 or s1 <= s2) and (not s3 or s1 <= s3) then
            s, e = s1, e1
        elseif s2 and (not s3 or s2 <= s3) then
            s, e = s2, e2
        else
            s, e = s3, e3
        end
        if not s then
            out[#out + 1] = seg:sub(pos)
            break
        end
        if s > pos then
            out[#out + 1] = seg:sub(pos, s - 1)
        end
        out[#out + 1] = "#"
        -- レンジ "+(20-30)" の外側符号は表示に不要なので剥がす
        local cap = seg:sub(s, e):gsub("^([%-%+])(%()", "%2")
        caps[#caps + 1] = cap
        pos = e + 1
    end
    return table.concat(out), caps
end

--[[
    翻訳テンプレートのプレースホルダへ数値を代入する。
]]--
local function substituteNums(template, caps, slotsList)
    -- slotsList がある場合: 照合キーの英語テンプレートに固定数値が含まれて
    -- おり、caps にはその固定数値も混ざっている。マーカー "#N" が指すのは
    -- 「N番目のプレースホルダ」なので、caps をプレースホルダ序数に
    -- 組み替える (固定数値ぶんはここで捨てる)。
    -- 例: "Every 4 seconds, Regenerate #% of Life over one second" に
    --     "Every 4 seconds, Regenerate 100% ..." を照合 → caps={4,100}、
    --     slots={false,1} → #1 には 100 が入る (4ではなく)。
    -- 複数の生キーが同じ正規化キーへ潰れることがあるため候補はリスト。
    -- テンプレートの全マーカーを埋められる候補を選ぶ。
    local phCaps = caps
    if slotsList then
        -- テンプレートが使うマーカー序数の集合
        local needed = {}
        if template:find("#%d") then
            for d in template:gmatch("#(%d)") do
                needed[tonumber(d)] = true
            end
        else
            local n = 0
            for _ in template:gmatch("#") do
                n = n + 1
                needed[n] = true
            end
        end
        -- マーカーを除いたテンプレート本文 (固定数値の実在チェック用)
        local tplLits = template:gsub("#%d?", "")
        -- 候補の採点: 全マーカーを埋められる (+2)、候補の固定数値が
        -- テンプレート本文に実在する (+1)。満点候補を優先し、どの候補も
        -- マーカーを埋め切れなければ従来の位置合わせに戻す。
        local best, bestScore
        for _, slots in ipairs(slotsList) do
            local cand = {}
            local litOk = true
            for k, cap in ipairs(caps) do
                local slot = slots[k]
                if slot then
                    cand[slot] = cap
                elseif not tplLits:find(cap, 1, true) then
                    litOk = false
                end
            end
            local full = true
            for n in pairs(needed) do
                if cand[n] == nil then
                    full = false
                    break
                end
            end
            local score = (full and 2 or 0) + (litOk and 1 or 0)
            if not best or score > bestScore then
                best, bestScore = cand, score
            end
            if score == 3 then
                break
            end
        end
        if bestScore and bestScore >= 2 then
            phCaps = best
        end
    end
    -- 添字付きマーカー "#N": プレースホルダN番目の数値を代入 (語順入替対応)
    if template:find("#%d") then
        return (template:gsub("#(%d)", function(d)
            return phCaps[tonumber(d)] or "#"
        end))
    end
    if #caps == 0 then
        return template
    end
    local i = 0
    return (template:gsub("#", function()
        i = i + 1
        return phCaps[i] or "#"
    end))
end

-- 固定数値を含む statmap キーのスロット表 (正規化キー → 捕獲位置ごとの
-- 「プレースホルダ序数 (数値)」または「固定数値 (false)」)。
-- 辞書には生キー ("Every 4 seconds, Regenerate #% ...") と正規化キー
-- ("Every # seconds, ...") の両方が載っており、正規化経路でヒットした
-- 場合は捕獲値に固定数値も混ざるため、この表で並びを補正する。
local statSlots = {}
if statmap then
    for k in pairs(statmap) do
        if k:find("%d") and k:find("#", 1, true) then
            local normKey, kcaps = normalizeNums(k)
            if normKey ~= k then
                local slots = {}
                local ord = 0
                for i, c in ipairs(kcaps) do
                    if c:find("#", 1, true) then
                        ord = ord + 1
                        slots[i] = ord
                    else
                        slots[i] = false
                    end
                end
                -- 同じ正規化キーに複数の生キーが潰れる場合があるため、
                -- スロット候補はリストで持ち、代入時に全マーカーを埋め
                -- られる候補を選ぶ
                local list = statSlots[normKey]
                if not list then
                    statSlots[normKey] = { slots }
                else
                    list[#list + 1] = slots
                end
            end
        end
    end
end

--[[
    一つの色なしセグメントを、優先順位に従って翻訳する。

    規則は先勝ち。公式辞書と完全一致を先に試し、数値入りMod、複合ラベル、
    パターン、部分翻訳の順に対象を広げる。patternsは全ミス行を走査するため、
    固定文言はJPDict.exactへ追加する。
]]--
local function translateSegment(seg)
    if seg == "" then
        return seg
    end
    -- 同じ英語キーがある場合、手動辞書よりもRePoEの公式日本語を優先する。
    -- 文脈依存語だけはJPDictのpreferManualで明示的に除外する。
    if gameExact and not preferManual[seg] then
        local official = gameExactCI(seg)
        if official then
            return official
        end
    end
    local hit = exact[seg]
    if hit then
        return hit
    end
    local lead, core, trail = seg:match("^(%s*)(.-)([%s:%.]*)$")
    --[[
        翻訳結果へ元の前後空白と句読点を戻す。

        訳が日本語の句点などで終わる場合は、末尾のピリオドを戻さない。
    ]]--
    local function rejoin(hit)
        local tr = trail
        if tr:find("%.", 1, false) and hit:match("[。…！？」』]$") then
            tr = tr:gsub("%.", "")
        end
        return lead .. hit .. tr
    end
    if core and core ~= seg and core ~= "" then
        if gameExact and not preferManual[core] then
            local official = gameExactCI(core)
            if official then
                return rejoin(official)
            end
        end
        hit = exact[core]
        if hit then
            return rejoin(hit)
        end
    end
    -- ゲームデータ辞書: アイテム名/ジェム名 (完全一致、大文字小文字の揺れ許容)
    if gameExact then
        hit = gameExactCI(seg)
        if hit then
            return hit
        end
        if core and core ~= seg and core ~= "" then
            hit = gameExactCI(core)
            if hit then
                return rejoin(hit)
            end
        end
        -- Vaal変容ジェム: PoBは "Vaal " + 変容ジェム名 を動的合成するため
        -- ("Vaal Earthquake of Amplification" 等)、辞書に完全名が無い。
        -- "Vaal " を剥がして本体を訳し、"ヴァール" を前置する。
        local baseName = core ~= "" and core or seg
        local vaalBody = baseName:match("^Vaal (.+)$")
        if vaalBody then
            local bodyHit = gameExactCI(vaalBody) or exact[vaalBody]
            if bodyHit then
                return rejoin("ヴァール" .. bodyHit)
            end
        end
        -- マジックアイテム名は「接頭辞 + ベース名 + 接尾辞」の複合文字列。
        -- RePoEのaffix辞書とベース名辞書を最長一致で組み合わせる。
        -- すべての語をゲーム辞書で解決できた場合だけ適用し、通常のUI文や
        -- スキル説明文を誤って分割翻訳しない。
        local tokens, gaps = {}, {}
        for word, gap in seg:gmatch("(%S+)(%s*)") do
            tokens[#tokens + 1] = word
            gaps[#gaps + 1] = gap
        end
        if #tokens > 1 then
            local parts, i, changed = {}, 1, false
            while i <= #tokens do
                local found, foundN, foundJ
                for n = math.min(5, #tokens - i + 1), 1, -1 do
                    local candidate = table.concat(tokens, " ", i, i + n - 1)
                    local candidateJ = gameExactCI(candidate)
                    if candidateJ then
                        found, foundN, foundJ = candidate, n, candidateJ
                        break
                    end
                end
                if not found then
                    parts = nil
                    break
                end
                parts[#parts + 1] = { text = foundJ, endToken = i + foundN - 1 }
                if found ~= foundJ then
                    changed = true
                end
                i = i + foundN
            end
            if parts and changed then
                local out, tokenPos = {}, 1
                for _, part in ipairs(parts) do
                    out[#out + 1] = part.text
                    out[#out + 1] = gaps[part.endToken] or ""
                    tokenPos = part.endToken + 1
                end
                return rejoin(table.concat(out))
            end
        end
    end
    -- ゲームデータ辞書: Mod文
    if statmap then
        -- (1) 固定数値を含むMod (辞書に生テキストで載る) を正規化前に直接照合。
        --     ただし seg 自体に生の "#" がある場合 (PoBがレンジ未確定を "# to #"
        --     で描画) は、値の "#N" を "#" へ展開するため正規化経路に回す。
        if not seg:find("#") then
            hit = statmap[seg]
            if hit then
                return hit
            end
            if core and core ~= seg and core ~= "" then
                hit = statmap[core]
                if hit then
                    return rejoin(hit)
                end
            end
        end
        -- (2) 数値を#に正規化して照合し、実数値を再代入。
        --     結果が原文と同じ (英語のまま素通しのテンプレート) なら
        --     ヒット扱いにせず後続の規則へ進む。
        local norm, caps = normalizeNums(seg)
        local tpl = statmap[norm]
        if tpl then
            local res = substituteNums(tpl, caps, statSlots[norm])
            if res ~= seg then
                return res
            end
        end
        -- (2b) core を正規化しても試す
        if core and core ~= seg and core ~= "" then
            local ncore, ncaps = normalizeNums(core)
            local ntpl = statmap[ncore]
            if ntpl then
                local res = substituteNums(ntpl, ncaps, statSlots[ncore])
                if res ~= core then
                    return rejoin(res)
                end
            end
        end
    end
    -- レア生成名: "<Prefix> <Suffix>" のちょうど2語 (例 "Ghoul Bite")。
    -- スキル名/アイテム名 (gameExact) と衝突する組み合わせ ("Storm Brand" 等)
    -- は上の gameExactCI が先にヒットするため、ここに到達するのは
    -- 辞書に無い自動生成名のみ。訳は JPWords.lua の非公式対訳。
    -- 動的な警告文は、固定部分だけでなく末尾のスキル名/スロット名も
    -- 再帰的にゲーム辞書へ通す。
    do
        local skill = seg:match("^You do not meet the Strength requirement of (.+)$")
        if skill then
            return "必要筋力を満たしていません: " .. translateSegment(skill)
        end
        skill = seg:match("^You do not meet the Dexterity requirement of (.+)$")
        if skill then
            return "必要敏捷を満たしていません: " .. translateSegment(skill)
        end
        skill = seg:match("^You do not meet the Intelligence requirement of (.+)$")
        if skill then
            return "必要知性を満たしていません: " .. translateSegment(skill)
        end
        skill = seg:match("^You do not meet the Omniscience requirement of (.+)$")
        if skill then
            return "必要オムニサイエンスを満たしていません: "
                .. translateSegment(skill)
        end
        local resource, skills = seg:match("^You do not have enough (.-) to use: (.+)$")
        if resource then
            local resourceNames = {
                ["Life"] = "ライフ", ["Mana"] = "マナ", ["Rage"] = "憤怒",
                ["Energy Shield"] = "エナジーシールド",
                ["Energy Shield and Mana"] = "エナジーシールドとマナ",
                ["Unreserved life%"] = "未予約ライフ%", ["Unreserved Mana%"] = "未予約マナ%",
            }
            return "使用に必要な"
                .. (resourceNames[resource] or translateSegment(resource))
                .. "が不足しています: " .. translateSegment(skills)
        end
        local slot = seg:match("^You have too many gems in your (.+) slot$")
        if slot then
            return "この装備にはジェムが多すぎます: "
                .. translateSegment(slot) .. "スロット"
        end
        local jewel = seg:match("^You are exceeding jewel limit with the jewel (.+)$")
        if jewel then
            return "ジュエルの装備上限を超えています: "
                .. translateSegment(jewel)
        end
        local slots = seg:match("^You have eligible items missing an anoint: (.+)$")
        if slots then
            return "アノイント可能なアイテムにアノイントがありません: "
                .. translateSegment(slots)
        end
    end
    if wordsPrefix and wordsSuffix then
        local target = (core and core ~= "" and core) or seg
        local w1, w2 = target:match("^(%a+) (%a+)$")
        if w1 then
            local pj = wordsPrefix[w1]
            local sj = wordsSuffix[w2]
            if pj and sj then
                local res = pj .. "の" .. sj
                if target == seg then
                    return res
                end
                return rejoin(res)
            end
        end
    end
    -- アイテムDB表示のメタ行: "Label: 内容" 形式。ラベルを訳し、内容は
    -- 再帰翻訳する (内容にスキル名・状態名等が含まれれば既存辞書で拾える)。
    -- 例: "Variant: Current (2 variants)" → "バリアント: 現在 (2 バリアント)"
    do
        local label, rest = seg:match("^([%a][%a%s]-):%s(.+)$")
        if label and metaLabels[label] then
            local jlabel = metaLabels[label]
            -- 内容の末尾 "(N variants)" を分離して個別処理
            local body, vcount = rest:match("^(.-)%s%((%d+) variants%)$")
            if body then
                local tb = translateSegment(body)
                return jlabel .. ": " .. tb .. " (" .. vcount .. " バリアント)"
            end
            -- "Drops from A or B or C" 形式は接続語と各要素を訳す
            local src = rest:match("^Drops from (.+)$")
            if src then
                local outp = { "ドロップ元: " }
                local first = true
                for part in (src .. " or "):gmatch("(.-) or ") do
                    if not first then
                        outp[#outp + 1] = " または "
                    end
                    outp[#outp + 1] = translateSegment(part)
                    first = false
                end
                return jlabel .. ": " .. table.concat(outp):gsub("^ドロップ元: ", "")
            end
            -- それ以外は内容をそのまま再帰翻訳
            local tr = translateSegment(rest)
            return jlabel .. ": " .. tr
        end
    end
    -- アイテム検索の種類フィルタは "Body Armour: Armour/Energy Shield"
    -- のように、翻訳可能な複数の部品から動的に合成される。全組み
    -- 合わせを辞書に列挙せず、このフィルタに限ってコロンとスラッシュ
    -- で分解する。通常のUI文やMod文のコロンには干渉しない。
    do
        local filterHeads = {
            ["Amulet"] = true, ["Body Armour"] = true, ["Boots"] = true,
            ["Dagger"] = true, ["Flask"] = true, ["Gloves"] = true,
            ["Helmet"] = true, ["Jewel"] = true, ["One Handed Sword"] = true,
            ["Shield"] = true, ["Staff"] = true,
        }
        local fHead, fValue = seg:match("^([^:]+):%s*(.+)$")
        if fHead and filterHeads[fHead] and exact[fHead] then
            local values = {}
            local changed = false
            for value in (fValue .. "/"):gmatch("(.-)/") do
                local translated = translateSegment(value)
                if translated ~= value then
                    changed = true
                end
                values[#values + 1] = translated
            end
            if changed then
                return exact[fHead] .. ": " .. table.concat(values, "/")
            end
        end
    end
    -- ドロップダウン複合ラベル: "名前<空白多数>説明1,説明2,..."
    -- TreeTabのタトゥー選択等は、検索でスタット文にもヒットさせるため
    -- 「表示名 + 空白48個 + node.sdのカンマ連結」を1本のラベル文字列に
    -- している。名前部と説明部を分けてそれぞれ翻訳する。
    do
        local dHead, dGap, dTail = seg:match("^(.-)(    +)(.*)$")
        if dHead and dHead ~= "" and dTail and dTail ~= "" then
            local th = translateSegment(dHead)
            local tt = translateSegment(dTail)
            if tt == dTail and dTail:find(",", 1, true) then
                -- 説明部は "," (空白なし) 連結。要素ごとに再試行する。
                local parts = {}
                local changed = false
                for part in (dTail .. ","):gmatch("(.-),") do
                    local tp = translateSegment(part)
                    if tp ~= part then
                        changed = true
                    end
                    parts[#parts + 1] = tp
                end
                if changed then
                    tt = table.concat(parts, ",")
                end
            end
            if th ~= dHead or tt ~= dTail then
                -- マップMod選択肢は、検索用の英語メタデータを32個の空白の後ろに
                -- 連結している。表示すべき名称ではないため、先頭ラベルだけを返す。
                if #dGap == 32 and th ~= dHead then
                    return th
                end
                return th .. dGap .. tt
            end
        end
    end
    -- ステータス差分行: "+71 Effective Hit Pool (+0.1%)" / "+10 Intelligence" 等
    -- (ツリーノードのツールチップでPoBが動的生成する行。ラベル部を辞書で訳す)
    do
        local target = (core and core ~= "" and core) or seg
        local num, label, pct = target:match("^([%+%-][%d%.,]+%%?) (.+) (%([%+%-][%d%.,]+%%?%))$")
        if not num then
            num, label = target:match("^([%+%-][%d%.,]+%%?) (.+)$")
        end
        if num and label then
            local lhit = exact[label]
            if lhit then
                local res = num .. " " .. lhit .. (pct and " " .. pct or "")
                if target == seg then
                    return res
                end
                return rejoin(res)
            end
        end
    end
    for i = 1, #patterns do
        local rule = patterns[i]
        local res, n = seg:gsub(rule[1], rule[2])
        if n > 0 then
            return res
        end
        -- 前後の空白/記号を除いた core でも試す (末尾スペース付き描画対策)
        if core and core ~= seg and core ~= "" then
            res, n = core:gsub(rule[1], rule[2])
            if n > 0 then
                return rejoin(res)
            end
        end
    end
    -- Mod候補は "[#% increased ...]" のように検索用テキストを
    -- 角括弧で包む。括弧の内側だけを statmap で再試行する。
    local bracketed = seg:match("^%[(.*)%]$")
    if bracketed then
        local tr = translateSegment(bracketed)
        if tr ~= bracketed then
            return "[" .. tr .. "]"
        end
    end
    -- 末尾タグ付き ("... (implicit)" / "... (Suffix)" 等) は
    -- タグを外して本文を再試行し、タグ自体も辞書で翻訳する。
    local head, tag = seg:match("^(.-)%s+(%([%a%s]+%))$")
    if head and head ~= "" then
        local tr = translateSegment(head)
        if tr ~= head then
            local tagCore = tag:sub(2, -2)
            local tagTr = translateSegment(tagCore)
            return tr .. " (" .. tagTr .. ")"
        end
    end
    -- カンマ結合リスト (ソケットグループのラベル等) は要素ごとに再試行
    if seg:find(", ", 1, true) then
        local parts = {}
        local changed = false
        local pos = 1
        while true do
            local s = seg:find(", ", pos, true)
            local part = s and seg:sub(pos, s - 1) or seg:sub(pos)
            local tr = translateSegment(part)
            if tr ~= part then
                changed = true
            end
            parts[#parts + 1] = tr
            if not s then
                break
            end
            pos = s + 2
        end
        if changed then
            return table.concat(parts, ", ")
        end
    end
    -- 条件ドロップダウンは2つのMod文を "/" で連結することがある。
    -- 各側は statmap で翻訳できるため、全体照合が外れた場合のみ個別に再試行する。
    if seg:find("/", 1, true) then
        local parts = {}
        local changed = false
        for part in (seg .. "/"):gmatch("(.-)/") do
            local tr = translateSegment(part)
            if tr ~= part then
                changed = true
            end
            parts[#parts + 1] = tr
        end
        if changed then
            return table.concat(parts, "/")
        end
    end
    return seg
end

--[[
    セグメントを翻訳し、未翻訳だった場合は診断ログへ記録する。
]]--
local function segWithLog(str)
    local tr = translateSegment(str)
    if tr == str then
        _G.JpRecordMiss(str)
    end
    return tr
end

--[[
    改行と色コードを保ちながら文字列全体を翻訳する。
]]--
local function translateRaw(text)
    -- 色コード付きの複数行ツールチップも全文で照合する。従来は色コードが
    -- あると下の行単位分割へ進むため、JPDict に登録済みのアイテム説明文が
    -- ヒットしなかった。訳文は先頭の色を維持して一色で描画する。
    -- Tooltip は改行ごとに DrawString が呼ばれる場合もあるため、単行でも
    -- 色コードを除いた全文照合を先に行う。これにより文中の用語だけが
    -- 日本語化され、文全体は英語のまま残る混在表示を防ぐ。
    if text:find("%^") then
        local firstColor = text:match("^(%^x%x%x%x%x%x%x)") or text:match("^(%^%d)") or ""
        local plain = text:gsub(ESC_HEX, ""):gsub(ESC_NUM, "")
        local tr = translateSegment(plain)
        if tr ~= plain then
            return firstColor .. tr
        end
        if text:find("\n", 1, true) then
            local joined = plain:gsub("%s*\n%s*", " ")
            tr = translateSegment(joined)
            if tr ~= joined then
                return firstColor .. tr
            end
        end
    end
    -- ツリーノードのMod文には途中に改行が埋め込まれていることがある
    -- ("...Damage for\neach Impale on Enemy")。辞書キーは改行なしなので、
    -- 色コードを含まない複数行テキストは先に「改行→空白」結合形で全文照合を
    -- 試み、ヒットすれば1行の訳として返す (ミスなら従来の行単位処理へ)。
    if text:find("\n", 1, true) and not text:find("%^") then
        local joined = text:gsub("%s*\n%s*", " ")
        local tr = translateSegment(joined)
        if tr ~= joined then
            return tr
        end
    end
    local out = {}
    local pos = 1
    local len = #text
    while pos <= len do
        local s1, e1 = text:find(ESC_HEX, pos)
        local s2, e2 = text:find(ESC_NUM, pos)
        -- 改行 "\n" もセグメント境界として扱う。PoBのアイテムセレクター等が
        -- "アイテム名\nベース種別" のように複数行を1回のDrawStringで渡す
        -- ケースで、辞書は行単位で登録されているためこの分割が必須。
        local s3 = text:find("\n", pos, true)
        local e3 = s3
        local s, e
        local isNewline = false
        if s1 and (not s2 or s1 <= s2) and (not s3 or s1 <= s3) then
            s, e = s1, e1
        elseif s2 and (not s3 or s2 <= s3) then
            s, e = s2, e2
        elseif s3 then
            s, e = s3, e3
            isNewline = true
        end
        if not s then
            out[#out + 1] = segWithLog(text:sub(pos))
            break
        end
        if s > pos then
            out[#out + 1] = segWithLog(text:sub(pos, s - 1))
        end
        out[#out + 1] = text:sub(s, e) -- 改行/エスケープはそのまま挿入
        pos = e + 1
    end
    return table.concat(out)
end

local trCache = {}
local trCount = 0
-- DrawStringへ渡された未翻訳文字列を診断用に記録する。
local missSet, missLog, missCount = nil, {}, 0

--[[
    未翻訳文字列の診断記録を有効または無効にする。
]]--
function _G.JpDebugMisses(enabled)
    if enabled then
        missSet = missSet or {}
    else
        missSet = nil
    end
    if _G.ConPrintf then
        ConPrintf("JPHook: miss log %s", enabled and "ON" or "OFF")
    end
end

--[[
    記録された未翻訳文字列をPoBのコンソールへ出力する。
]]--
function _G.JpDumpMisses(limit)
    limit = limit or 200
    if not missLog[1] then
        if _G.ConPrintf then
            ConPrintf("JPHook: 未翻訳記録はありません。先にJpDebugMisses(true)を実行してください")
        end
        return
    end
    if _G.ConPrintf then
        ConPrintf("JPHook: %d unique untranslated strings (showing up to %d):", missCount, limit)
        for i = 1, math.min(#missLog, limit) do
            ConPrintf("[%d] %s", i, missLog[i])
        end
    end
end

-- ゲーム内表記に合わせる用語の最終統一。ゲームデータ辞書と手動辞書の
-- どちらを経由した文でも同じ表記にする。
local TERMINOLOGY = {
    ["shield"] = "盾",
    ["クリティカル率"] = "クリ率",
    ["クリティカル倍率"] = "クリ倍率",
    ["クリティカル効果"] = "クリ効果",
    ["ハーエンブレイス"] = "彼女の抱擁",
    ["威圧"] = "威嚇",
    ["インペイル数"] = "串刺し数",
    ["フラジャイルリグロウス"] = "儚い再生",
    ["Augyre"] = "アージャイア",
    ["アバターオブファイア"] = "アバターオブファイアー",
    ["Manastorm"] = "マナストーム",
    ["manastorm"] = "マナストーム",
    ["Gamblesprint"] = "ギャンブルスプリント",
    ["ファナティシズム"] = "熱狂",
    ["フィナティシズム"] = "熱狂",
    ["アクセラレーションシュライン"] = "加速のシュライン",
    ["ブルータルシュライン"] = "残忍なシュライン",
    ["ディヴァインシュライン"] = "神のシュライン",
    ["ディバインシュライン"] = "神のシュライン",
    ["エコーイングシュライン"] = "反響するシュライン",
    ["反響のシュライン"] = "反響するシュライン",
    ["グルームシュライン"] = "暗闇のシュライン",
    ["グレーターフリージングシュライン"] = "グレーター凍結のシュライン",
    ["グレーターショッキングシュライン"] = "グレーター感電のシュライン",
    ["グレータースケルタルシュライン"] = "グレーター骨のシュライン",
    ["インペネトラブルシュライン"] = "鉄壁のシュライン",
    ["インぺネトラブルシュライン"] = "鉄壁のシュライン",
    ["イルーシブ状態"] = "身躱し状態",
    ["イルーシブ"] = "身躱し",
    ["ディヴィニティ"] = "神性",
    ["ワイルドサヴェジェニー"] = "野生の獰猛さ",
    ["ワイルドサヴェジェリー"] = "野生の獰猛さ",
    ["ペンデュラムオブデストラクション"] = "破壊の中心",
    ["バスティオンオブホープ"] = "希望の要塞",
    ["マグマティックストライク"] = "マグマストライク",
    ["ゲイルフォース"] = "強風",
    ["カオティックマイト"] = "混沌の力",
    ["サクリフィシャルジール"] = "犠牲的熱意",
    ["フォーティファイ"] = "堅牢化",
    ["フェージング状態"] = "透明化状態",
    ["フォーティフィケーション"] = "堅牢化",
    ["テイルウィンド"] = "追い風",
    ["アルケミストジーニアス"] = "錬金術師の天才",
    ["マニアスタック"] = "躁病スタック",
    ["マニア"] = "躁病",
    ["メイム"] = "重傷",
    ["ヒンダー"] = "妨害",
    ["エクスコミュニケート"] = "破門",
    ["阻害"] = "妨害",
    ["デビリテート"] = "弱体化",
    ["コロージョン"] = "腐食",
    ["焼け焦げたグラウンド"] = "焦げ領域",
    ["スコーチドグラウンド"] = "焦げ領域",
    ["脆弱グラウンド"] = "脆弱領域",
    ["消耗グラウンド"] = "消耗領域",
    ["イグナイト"] = "発火",
    ["クラッシュ状態"] = "破砕状態",
    ["クラッシュ"] = "破砕",
    ["ハロウイングフレイム"] = "聖別の炎",
    ["アンナーブ状態"] = "狼狽状態",
    ["アンナーブ"] = "狼狽",
    ["グラスピングヴァイン"] = "束縛する蔦",
    ["グランスピングヴァウン"] = "束縛する蔦",
    ["菌類の地面"] = "真菌領域",
}

-- 接頭辞を含むシュライン名は、短い語を先に置換すると
-- 「レッサー加速のシュライン」のような誤った語順になるため長い語から処理する。
local SHRINE_TERMINOLOGY = {
    {
        "レッサーアクセラレーションシュライン",
        "加速のレッサーシュライン",
    },
    {
        "レッサーブルータルシュライン",
        "残忍なレッサーシュライン",
    },
    {
        "レッサーインペネトラブルシュライン",
        "鉄壁のレッサーシュライン",
    },
    {
        "レッサーマッシブシュライン",
        "巨大化のレッサーシュライン",
    },
    {
        "レッサーリプレニッシングシュライン",
        "補充のレッサーシュライン",
    },
    {
        "レッサーレジスタンスシュライン",
        "耐性のレッサーシュライン",
    },
    {
        "マッシブシュライン",
        "巨大化のシュライン",
    },
    {
        "リプレニッシングシュライン",
        "補充のシュライン",
    },
    {
        "レジスタンスシュライン",
        "耐性のシュライン",
    },
    {
        "レゾネイティングシュライン",
        "チャージのシュライン",
    },
}
--[[
    翻訳後の用語をプロジェクトで採用する表記へ統一する。
]]--
local function normalizeTerminology(str)
    -- ゲーム辞書には接頭辞のない表記もあるが、すでに「グレーター」が
    -- 付いている文を再置換して二重にしない。
    if not str:find("グレーター感電のシュライン", 1, true) then
        str = str:gsub("感電のシュライン", "グレーター感電のシュライン")
    end
    if not str:find("グレーター骨のシュライン", 1, true) then
        str = str:gsub("スケルトンのシュライン", "グレーター骨のシュライン")
    end
    for _, pair in ipairs(SHRINE_TERMINOLOGY) do
        str = str:gsub(pair[1], pair[2])
    end
    for from, to in pairs(TERMINOLOGY) do
        str = str:gsub(from, to)
    end
    return str
end

--[[
    キャッシュを利用して表示文字列を翻訳する。
]]--
local function jp(text)
    if not state.enabled or type(text) ~= "string" or text == "" then
        return text
    end
    local hit = trCache[text]
    if hit ~= nil then
        return hit
    end
    local ok, res = pcall(translateRaw, text)
    if not ok then
        res = text
    end
    if type(res) == "string" then
        res = normalizeTerminology(res)
    end
    if trCount >= 20000 then
        trCache = {}
        trCount = 0
    end
    trCache[text] = res
    trCount = trCount + 1
    -- 診断: 翻訳が変化しなかった (=辞書ミス) 文字列を最大2000件まで記録
    if missSet and res == text and #text >= 3 and text:match("[%a]") and not missSet[text] then
        missSet[text] = true
        missCount = missCount + 1
        if #missLog < 2000 then
            missLog[#missLog + 1] = text
        end
    end
    return res
end

--[[
    UI辞書を入れ替え、翻訳キャッシュを破棄する。
]]--
function _G.JpTranslateReload(dict, game, words)
    if dict then
        exact = dict.exact or {}
        patterns = dict.patterns or {}
        preferManual = dict.preferManual or {}
        state.exact, state.patterns, state.preferManual = exact, patterns, preferManual
    end
    if game then
        gameExact = game.exact or {}
        statmap = game.statmap or {}
        gameExactLower = nil
        state.gameExact, state.statmap = gameExact, statmap
    end
    if words then
        wordsPrefix = words.prefix or {}
        wordsSuffix = words.suffix or {}
        state.wordsPrefix, state.wordsSuffix = wordsPrefix, wordsSuffix
    end
    trCache, trCount = {}, 0
end

_G.JpNormalizeNums = normalizeNums
_G.JpTranslate = jp

-- 旧版パッチが参照する公開名。新規コードではJpTranslateを使用する。
_G.JP_Translate = _G.JpTranslate
