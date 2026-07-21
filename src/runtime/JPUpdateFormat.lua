--[[
    辞書更新パッケージの共有フォーマット処理。

    ダウンロードした内容をLuaコードとして実行しないための中核であり、
    「タブ区切りのデータ + 厳格なパーサ」だけで辞書を受け渡しする。
    PoBランタイム (JPHookUpdate.lua) とビルドツール (tools/dump_dict.lua)
    の両方から読み込まれるため、PoBのグローバルへ依存してはならない。
]]--

local Format = {
    -- 辞書パッケージの先頭行。
    MAGIC_DICT = "#POBJP-DICT 2",
    -- 配布バージョンファイルの先頭行。
    MAGIC_VER = "#POBJP-VER 1",
    -- ローカル状態ファイルの先頭行。
    MAGIC_STATE = "#POBJP-STATE 1",
    -- パッケージの終端行。欠けている場合は切断されたデータとして拒否する。
    TRAILER = "#END",
    MAX_BYTES = 16 * 1024 * 1024,
    MAX_LINES = 300000,
    MAX_FIELD_BYTES = 65536,
}

-- セクション名から行の解釈方法への対応表。
local SECTION_KINDS = {
    ["ui.exact"] = "kv",
    ["ui.patterns"] = "pattern",
    ["ui.prefermanual"] = "set",
    ["words.prefix"] = "kv",
    ["words.suffix"] = "kv",
    ["game.exact"] = "kv",
    ["game.statmap"] = "kv",
}

local SECTION_LIMITS = {
    ["ui.exact"] = 50000,
    ["ui.patterns"] = 10000,
    ["ui.prefermanual"] = 50000,
    ["words.prefix"] = 50000,
    ["words.suffix"] = 50000,
    ["game.exact"] = 250000,
    ["game.statmap"] = 250000,
}

-- エスケープ対象の文字。タブは列区切り、改行は行区切りに使用するため必須。
local ESCAPE_MAP = {
    ["\\"] = "\\\\",
    ["\t"] = "\\t",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
}

-- エスケープ解除の対応表。ここに無いエスケープは不正として拒否する。
local UNESCAPE_MAP = {
    ["\\"] = "\\",
    ["t"] = "\t",
    ["n"] = "\n",
    ["r"] = "\r",
}

--[[
    フィールド値をエスケープする。
]]--
function Format.escapeField(value)
    return (value:gsub("[\\\t\r\n]", ESCAPE_MAP))
end

--[[
    フィールド値のエスケープを解除する。不正なエスケープはnilを返す。
]]--
function Format.unescapeField(value)
    if #value > Format.MAX_FIELD_BYTES or value:find("\0", 1, true) then
        return nil
    end
    local parts = {}
    local index = 1
    while true do
        local mark = value:find("\\", index, true)
        if not mark then
            parts[#parts + 1] = value:sub(index)
            break
        end
        parts[#parts + 1] = value:sub(index, mark - 1)
        local resolved = UNESCAPE_MAP[value:sub(mark + 1, mark + 1)]
        if not resolved then
            return nil
        end
        parts[#parts + 1] = resolved
        index = mark + 2
    end
    local result = table.concat(parts)
    if #result > Format.MAX_FIELD_BYTES or result:find("\0", 1, true) then
        return nil
    end
    return result
end

--[[
    Luaパターンを構造的に走査し、キャプチャ数を返す。
    未完のキャプチャ、未終端の文字集合、末尾の%はエラーとして拒否する。
    文字集合 [ ] の内側の括弧はリテラルであるため数えない。
]]--
local function analyzePattern(pattern)
    local captures = 0
    local depth = 0
    local index = 1
    local length = #pattern
    while index <= length do
        local char = pattern:sub(index, index)
        if char == "%" then
            if index == length then
                return nil, "末尾の%"
            end
            index = index + 2
        elseif char == "[" then
            local cursor = index + 1
            if pattern:sub(cursor, cursor) == "^" then
                cursor = cursor + 1
            end
            if pattern:sub(cursor, cursor) == "]" then
                -- 集合先頭の ] はリテラルとして扱われる。
                cursor = cursor + 1
            end
            while cursor <= length and pattern:sub(cursor, cursor) ~= "]" do
                if pattern:sub(cursor, cursor) == "%" then
                    cursor = cursor + 2
                else
                    cursor = cursor + 1
                end
            end
            if cursor > length then
                return nil, "未終端の文字集合"
            end
            index = cursor + 1
        elseif char == "(" then
            captures = captures + 1
            depth = depth + 1
            index = index + 1
        elseif char == ")" then
            if depth == 0 then
                return nil, "対応しない閉じ括弧"
            end
            depth = depth - 1
            index = index + 1
        else
            index = index + 1
        end
    end
    if depth ~= 0 then
        return nil, "未完のキャプチャ"
    end
    return captures
end

--[[
    翻訳ルールとして安全に使用できるパターンと置換文字列かを検証する。
    不正なパターンは描画フック内で例外となりPoBを巻き込むため、
    適用前に必ずここで拒否する。
]]--
function Format.validatePattern(pattern, replacement)
    if pattern == "" then
        return false, "空のパターン"
    end
    local captures, analyzeErr = analyzePattern(pattern)
    if not captures then
        return false, "不正なパターン: " .. analyzeErr
    end
    local probeOk, probeErr = pcall(string.find, "", pattern)
    if not probeOk then
        return false, "不正なパターン: " .. tostring(probeErr)
    end
    local index = 1
    while true do
        local mark = replacement:find("%", index, true)
        if not mark then
            break
        end
        local ref = replacement:sub(mark + 1, mark + 1)
        if ref == "%" then
            index = mark + 2
        else
            local digit = tonumber(ref)
            if not digit then
                return false, "置換内の不正な%指定: " .. ref
            end
            if digit > captures and not (digit == 1 and captures == 0) then
                return false, "キャプチャ番号が範囲外: %" .. ref
            end
            index = mark + 2
        end
    end
    return true
end

--[[
    バージョン文字列を数値の配列へ分解する。
]]--
local function versionParts(version)
    local parts = {}
    for digits in tostring(version or ""):gmatch("%d+") do
        parts[#parts + 1] = tonumber(digits)
    end
    return parts
end

--[[
    バージョンを比較し、-1 / 0 / 1 を返す。
]]--
function Format.compareVersions(a, b)
    local left = versionParts(a)
    local right = versionParts(b)
    local count = math.max(#left, #right)
    for index = 1, count do
        local x = left[index] or 0
        local y = right[index] or 0
        if x < y then
            return -1
        end
        if x > y then
            return 1
        end
    end
    return 0
end

--[[
    aがbより新しいバージョンかを返す。
]]--
function Format.isNewer(a, b)
    return Format.compareVersions(a, b) > 0
end

--[[
    テキストを行の配列へ分割する。CRを含むデータは受け付けない。
]]--
local function splitLines(text)
    if #text > Format.MAX_BYTES then
        return nil, "データが大きすぎます"
    end
    if text:find("\r", 1, true) then
        return nil, "CRを含んでいます (LFのみ使用可)"
    end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        lines[#lines + 1] = line
        if #lines > Format.MAX_LINES then
            return nil, "行数が多すぎます"
        end
        if #line > Format.MAX_FIELD_BYTES * 2 + 1 then
            return nil, "1行が長すぎます"
        end
    end
    -- 末尾の改行由来の空行を取り除く。
    while #lines > 0 and lines[#lines] == "" do
        lines[#lines] = nil
    end
    return lines
end

--[[
    キーと値の2フィールド行を解析する。タブ数が1以外なら失敗する。
]]--
local function parsePair(line)
    local tabAt = line:find("\t", 1, true)
    if not tabAt then
        return nil, nil, "タブ区切りがありません"
    end
    local keyRaw = line:sub(1, tabAt - 1)
    local valueRaw = line:sub(tabAt + 1)
    if valueRaw:find("\t", 1, true) then
        return nil, nil, "タブが多すぎます"
    end
    local key = Format.unescapeField(keyRaw)
    local value = Format.unescapeField(valueRaw)
    if not key or not value then
        return nil, nil, "不正なエスケープ"
    end
    if key == "" then
        return nil, nil, "空のキー"
    end
    return key, value
end

--[[
    辞書更新パッケージを解析する。成功時はパッケージ、失敗時はnilと
    エラーメッセージを返す。入力は決してLuaコードとして評価されない。
]]--
function Format.parsePackage(text)
    if type(text) ~= "string" then
        return nil, "文字列ではありません"
    end
    local lines, splitErr = splitLines(text)
    if not lines then
        return nil, splitErr
    end
    if lines[1] ~= Format.MAGIC_DICT then
        return nil, "未対応の形式です"
    end
    if lines[#lines] ~= Format.TRAILER then
        return nil, "終端行がありません (切断されたデータ)"
    end

    local package = {
        ui = { exact = {}, patterns = {}, preferManual = {} },
        words = { prefix = {}, suffix = {} },
        game = { exact = {}, statmap = {} },
    }
    local kind = nil
    local target = nil
    local section = nil
    local hasWords = false
    local hasGame = false
    local sectionCounts = {}
    local seenSections = {}
    local sawVersion = false

    for number = 2, #lines - 1 do
        local line = lines[number]
        local versionValue = line:match("^#version=([%w%.%-]+)$")
        local sectionName = line:match("^%[([%w%.]+)%]$")
        if versionValue then
            if sawVersion or section then
                return nil, (number .. "行目: バージョン行の位置または重複が不正です")
            end
            sawVersion = true
            package.version = versionValue
        elseif sectionName then
            kind = SECTION_KINDS[sectionName]
            if not kind then
                return nil, (number .. "行目: 未対応のセクションです")
            end
            if seenSections[sectionName] then
                return nil, (number .. "行目: セクションが重複しています")
            end
            seenSections[sectionName] = true
            section = sectionName
            sectionCounts[section] = sectionCounts[section] or 0
            if sectionName == "ui.exact" then
                target = package.ui.exact
            elseif sectionName == "ui.patterns" then
                target = package.ui.patterns
            elseif sectionName == "ui.prefermanual" then
                target = package.ui.preferManual
            elseif sectionName == "words.prefix" then
                target = package.words.prefix
                hasWords = true
            elseif sectionName == "words.suffix" then
                target = package.words.suffix
                hasWords = true
            elseif sectionName == "game.exact" then
                target = package.game.exact
                hasGame = true
            elseif sectionName == "game.statmap" then
                target = package.game.statmap
                hasGame = true
            end
        elseif kind == "kv" then
            local key, value, pairErr = parsePair(line)
            if not key then
                return nil, (number .. "行目: " .. pairErr)
            end
            if target[key] ~= nil then
                return nil, (number .. "行目: キーが重複しています")
            end
            target[key] = value
        elseif kind == "pattern" then
            local pattern, replacement, pairErr = parsePair(line)
            if not pattern then
                return nil, (number .. "行目: " .. pairErr)
            end
            local okPattern, patternErr = Format.validatePattern(pattern, replacement)
            if not okPattern then
                return nil, (number .. "行目: " .. patternErr)
            end
            target[#target + 1] = { pattern, replacement }
        elseif kind == "set" then
            if line:find("\t", 1, true) then
                return nil, (number .. "行目: タブは使用できません")
            end
            local key = Format.unescapeField(line)
            if not key or key == "" then
                return nil, (number .. "行目: 不正なキー")
            end
            if target[key] then
                return nil, (number .. "行目: キーが重複しています")
            end
            target[key] = true
        else
            return nil, (number .. "行目: セクション外の行")
        end
        if not sectionName and not versionValue and section then
            sectionCounts[section] = sectionCounts[section] + 1
            if sectionCounts[section] > SECTION_LIMITS[section] then
                return nil, (number .. "行目: " .. section .. " の件数が上限を超えました")
            end
        end
    end

    if not package.version then
        return nil, "バージョン行がありません"
    end
    if not next(package.ui.exact) then
        return nil, "ui.exact が空です"
    end
    if not hasWords then
        package.words = nil
    end
    if not hasGame then
        package.game = nil
    end
    return package
end

--[[
    配布用パッケージとして必要な辞書が十分に含まれることを検証する。
]]--
function Format.validateComplete(package)
    if type(package) ~= "table" or type(package.ui) ~= "table"
        or type(package.words) ~= "table" or type(package.game) ~= "table" then
        return false, "必須セクションがありません"
    end
    local required = {
        { "ui.exact", package.ui.exact, 100 },
        { "words.prefix", package.words.prefix, 10 },
        { "game.exact", package.game.exact, 1000 },
        { "game.statmap", package.game.statmap, 1000 },
    }
    for index = 1, #required do
        local name, value, minimum = required[index][1], required[index][2], required[index][3]
        local count = 0
        for _ in pairs(value or {}) do
            count = count + 1
        end
        if count < minimum then
            return false, name .. " の件数が不足しています: " .. count
        end
    end
    return true
end

--[[
    テーブルのキーをソートした配列で返す。出力を決定的にするために使う。
]]--
local function sortedKeys(map)
    local keys = {}
    for key in pairs(map) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys
end

--[[
    キーと値のセクションを出力へ追記する。
]]--
local function appendPairs(out, name, map)
    out[#out + 1] = "[" .. name .. "]"
    local keys = sortedKeys(map)
    for index = 1, #keys do
        local key = keys[index]
        out[#out + 1] = Format.escapeField(key) .. "\t" .. Format.escapeField(map[key])
    end
end

--[[
    辞書更新パッケージを直列化する。パターンはここでも検証し、
    不正なルールを配布物へ混入させない。
]]--
function Format.serializePackage(package)
    if type(package.version) ~= "string" or not package.version:match("^[%w%.%-]+$") then
        return nil, "バージョンが不正です"
    end
    local out = { Format.MAGIC_DICT, "#version=" .. package.version }
    appendPairs(out, "ui.exact", package.ui.exact)

    out[#out + 1] = "[ui.patterns]"
    for index = 1, #package.ui.patterns do
        local rule = package.ui.patterns[index]
        local okPattern, patternErr = Format.validatePattern(rule[1], rule[2])
        if not okPattern then
            return nil, ("patterns[" .. index .. "]: " .. patternErr)
        end
        out[#out + 1] = Format.escapeField(rule[1]) .. "\t" .. Format.escapeField(rule[2])
    end

    out[#out + 1] = "[ui.prefermanual]"
    local manualKeys = sortedKeys(package.ui.preferManual)
    for index = 1, #manualKeys do
        out[#out + 1] = Format.escapeField(manualKeys[index])
    end

    if package.words then
        appendPairs(out, "words.prefix", package.words.prefix)
        appendPairs(out, "words.suffix", package.words.suffix)
    end
    if package.game then
        appendPairs(out, "game.exact", package.game.exact)
        appendPairs(out, "game.statmap", package.game.statmap)
    end
    out[#out + 1] = Format.TRAILER
    return table.concat(out, "\n") .. "\n"
end

--[[
    バージョンファイルと状態ファイルの key=value 形式を解析する。
]]--
function Format.parseKeyValues(text, magic)
    if type(text) ~= "string" then
        return nil, "文字列ではありません"
    end
    local lines, splitErr = splitLines(text)
    if not lines then
        return nil, splitErr
    end
    if lines[1] ~= magic then
        return nil, "未対応の形式です"
    end
    local values = {}
    for number = 2, #lines do
        local key, value = lines[number]:match("^([%l%d]+)=([%w%.%-_:]+)$")
        if not key then
            return nil, (number .. "行目: 不正な行")
        end
        if values[key] ~= nil then
            return nil, (number .. "行目: キーが重複しています")
        end
        values[key] = value
    end
    return values
end

--[[
    key=value 形式のファイル内容を直列化する。
]]--
function Format.serializeKeyValues(values, magic)
    local out = { magic }
    local keys = sortedKeys(values)
    for index = 1, #keys do
        out[#out + 1] = keys[index] .. "=" .. tostring(values[keys[index]])
    end
    return table.concat(out, "\n") .. "\n"
end

-- sha256はLuaJITのbitライブラリが必要。無い環境ではnilのままとし、
-- 呼び出し側がサイズ検証などへ切り替える。
local bitOk, bitLib = pcall(require, "bit")
if bitOk and type(bitLib) == "table" and bitLib.band and bitLib.ror then
    local band = bitLib.band
    local bxor = bitLib.bxor
    local bnot = bitLib.bnot
    local rshift = bitLib.rshift
    local ror = bitLib.ror

    -- sha256のラウンド定数。
    local ROUND_K = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    }

    --[[
        値を32ビット非負整数へ正規化する。
    ]]--
    local function u32(value)
        return value % 0x100000000
    end

    --[[
        メッセージ長からsha256のパディングを作成する。
    ]]--
    local function buildPadding(length)
        local zeros = (55 - length) % 64
        local bits = length * 8
        local high = math.floor(bits / 0x100000000)
        local low = bits % 0x100000000
        return "\128" .. string.rep("\0", zeros)
            .. string.char(
                math.floor(high / 0x1000000) % 256, math.floor(high / 0x10000) % 256,
                math.floor(high / 0x100) % 256, high % 256,
                math.floor(low / 0x1000000) % 256, math.floor(low / 0x10000) % 256,
                math.floor(low / 0x100) % 256, low % 256)
    end

    --[[
        データのsha256ハッシュを16進文字列で返す。
    ]]--
    function Format.sha256(message)
        local h0, h1, h2, h3 = 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
        local h4, h5, h6, h7 = 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        local padded = message .. buildPadding(#message)
        local w = {}
        for chunk = 1, #padded, 64 do
            for index = 0, 15 do
                local b1, b2, b3, b4 = padded:byte(chunk + index * 4, chunk + index * 4 + 3)
                w[index + 1] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
            end
            for index = 17, 64 do
                local x = w[index - 15]
                local y = w[index - 2]
                local s0 = u32(bxor(ror(x, 7), ror(x, 18), rshift(x, 3)))
                local s1 = u32(bxor(ror(y, 17), ror(y, 19), rshift(y, 10)))
                w[index] = (w[index - 16] + s0 + w[index - 7] + s1) % 0x100000000
            end
            local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
            for index = 1, 64 do
                local s1 = u32(bxor(ror(e, 6), ror(e, 11), ror(e, 25)))
                local ch = u32(bxor(band(e, f), band(bnot(e), g)))
                local t1 = (h + s1 + ch + ROUND_K[index] + w[index]) % 0x100000000
                local s0 = u32(bxor(ror(a, 2), ror(a, 13), ror(a, 22)))
                local maj = u32(bxor(band(a, b), band(a, c), band(b, c)))
                local t2 = (s0 + maj) % 0x100000000
                h, g, f = g, f, e
                e = (d + t1) % 0x100000000
                d, c, b = c, b, a
                a = (t1 + t2) % 0x100000000
            end
            h0, h1, h2, h3 = (h0 + a) % 0x100000000, (h1 + b) % 0x100000000,
                (h2 + c) % 0x100000000, (h3 + d) % 0x100000000
            h4, h5, h6, h7 = (h4 + e) % 0x100000000, (h5 + f) % 0x100000000,
                (h6 + g) % 0x100000000, (h7 + h) % 0x100000000
        end
        return string.format("%08x%08x%08x%08x%08x%08x%08x%08x", h0, h1, h2, h3, h4, h5, h6, h7)
    end
end

return Format
