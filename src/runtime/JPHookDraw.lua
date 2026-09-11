--[[
    日本語文字列のレイアウトを作成し、PoBの描画APIへ接続する。
]]--

-- 16進数形式の描画色コード。
local ESC_HEX = "%^x%x%x%x%x%x%x"
-- 数値形式の描画色コード。
local ESC_NUM = "%^%d"
-- アトラスにない文字の相対送り幅。
local MISS_ADV = 0.75

--[[
    描画コンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local Draw = JpHook.Draw

    --[[
        翻訳結果と、必要な場合は日本語用レイアウトを返す。
    ]]--
    local function resolve(ctx, text)
        local translated = _G.JpTranslate(text)
        -- 表示翻訳を無効にしても、設定メニューなどの日本語リテラルは
        -- 日本語フォントで描画する。
        local layout = ctx.faces and type(translated) == "string"
            and ctx.layout(translated)
        return translated, layout
    end

    --[[
        文字列を描画用トークンへ変換するレイアウト処理を登録する。
    ]]--
    local function createLayout(ctx)
        local layoutCache = {}
        local layoutCount = 0

        --[[
            指定位置のUTF-8文字をコードポイントへ変換する。
        ]]--
        local function decodeCodepoint(text, index)
            local byte = text:byte(index)
            if byte < 0xC0 then
                return byte, index + 1
            elseif byte < 0xE0 then
                return (byte % 0x20) * 0x40 + (text:byte(index + 1) or 0) % 0x40, index + 2
            elseif byte < 0xF0 then
                return ((byte % 0x10) * 0x40 + (text:byte(index + 1) or 0) % 0x40) * 0x40
                    + (text:byte(index + 2) or 0) % 0x40, index + 3
            end
            return (((byte % 0x08) * 0x40 + (text:byte(index + 1) or 0) % 0x40) * 0x40
                + (text:byte(index + 2) or 0) % 0x40) * 0x40
                + (text:byte(index + 3) or 0) % 0x40, index + 4
        end

        --[[
            一行を色コード、ASCII文字列、日本語グリフへ分割する。
        ]]--
        local function buildLineTokens(line)
            local tokens = {}
            local runStart
            local index = 1
            local hasJapanese = false

            --[[
                連続するASCII文字列をトークンとして確定する。
            ]]--
            local function flushRun(endIndex)
                if runStart then
                    tokens[#tokens + 1] = { "run", line:sub(runStart, endIndex) }
                    runStart = nil
                end
            end

            while index <= #line do
                local byte = line:byte(index)
                if byte == 94 then
                    local escape = line:match("^" .. ESC_HEX, index)
                        or line:match("^" .. ESC_NUM, index)
                    if escape then
                        flushRun(index - 1)
                        tokens[#tokens + 1] = { "esc", escape }
                        index = index + #escape
                    else
                        runStart = runStart or index
                        index = index + 1
                    end
                elseif byte < 0x80 then
                    runStart = runStart or index
                    index = index + 1
                else
                    flushRun(index - 1)
                    local codepoint, nextIndex = decodeCodepoint(line, index)
                    if ctx.baseGlyphs and ctx.baseGlyphs[codepoint] then
                        tokens[#tokens + 1] = { "jp", codepoint }
                    else
                        tokens[#tokens + 1] = { "miss", nil, codepoint }
                    end
                    hasJapanese = true
                    index = nextIndex
                end
            end
            flushRun(#line)
            return tokens, hasJapanese
        end

        ctx.layout = function(text)
            local cached = layoutCache[text]
            if cached ~= nil then
                return cached
            end

            local result = false
            if text:find("[\128-\255]") then
                result = {}
                local hasJapanese = false
                local start = 1
                while true do
                    local newline = text:find("\n", start, true)
                    local line = newline and text:sub(start, newline - 1) or text:sub(start)
                    local tokens, lineHasJapanese = buildLineTokens(line)
                    hasJapanese = hasJapanese or lineHasJapanese
                    result[#result + 1] = tokens
                    if not newline then
                        break
                    end
                    start = newline + 1
                end
                if not hasJapanese then
                    result = false
                end
            end

            if layoutCount >= 8000 then
                layoutCache = {}
                layoutCount = 0
            end
            layoutCache[text] = result
            layoutCount = layoutCount + 1
            return result
        end

        ctx.clearLayoutCache = function()
            layoutCache = {}
            layoutCount = 0
        end
        return true
    end

    --[[
        PoBの文字列描画APIを日本語対応版へ置き換える。
    ]]--
    local function installApiHooks(ctx)
        local originalDrawString = DrawString
        local originalDrawStringWidth = DrawStringWidth
        local originalDrawStringCursorIndex = DrawStringCursorIndex

        --[[
            一行分の描画幅を計算し、文字高とフォント別に保存する。
        ]]--
        local function lineWidth(tokens, height, font)
            local key = height .. font
            local memo = tokens.w
            if memo and memo[key] then
                return memo[key]
            end

            local face = ctx.pickFace(height)
            local glyphs = face.glyphs
            local scale = height / face.unitH
            local width = 0
            for i = 1, #tokens do
                local token = tokens[i]
                if token[1] == "run" then
                    width = width + originalDrawStringWidth(height, font, token[2])
                elseif token[1] == "jp" then
                    local glyph = glyphs[token[2]]
                    width = width + (glyph and glyph[7] * scale or height * MISS_ADV)
                elseif token[1] == "miss" then
                    width = width + height * MISS_ADV
                end
            end
            if not memo then
                memo = {}
                tokens.w = memo
            end
            memo[key] = width
            return width
        end

        --[[
            配置指定に応じた行の描画開始位置を返す。
        ]]--
        local function alignedX(tokens, left, align, height, font)
            if not align or align == "LEFT" then
                return left
            end
            local width = lineWidth(tokens, height, font)
            if align == "CENTER" then
                return (GetScreenSize() - width) / 2 + left
            elseif align == "RIGHT" then
                return GetScreenSize() - width - left
            elseif align == "CENTER_X" then
                return left - width / 2
            elseif align == "RIGHT_X" then
                return left - width
            end
            return left
        end

        --[[
            一行分のトークンを順番に描画する。
        ]]--
        local function drawLine(tokens, left, top, align, height, font)
            local face = ctx.pickFace(height)
            local glyphs = face.glyphs
            local scale = height / face.unitH
            local x = math.floor(alignedX(tokens, left, align, height, font) + 0.5)
            local image = ctx.getAtlas(face)

            for i = 1, #tokens do
                local token = tokens[i]
                local kind = token[1]
                if kind == "esc" then
                    SetDrawColor(token[2])
                elseif kind == "run" then
                    originalDrawString(x, top, "LEFT", height, font, token[2])
                    x = x + originalDrawStringWidth(height, font, token[2])
                elseif kind == "jp" then
                    local glyph = glyphs[token[2]]
                    if glyph then
                        if image then
                            DrawImage(image,
                                math.floor(x + glyph[5] * scale + 0.5),
                                math.floor(top + glyph[6] * scale + 0.5),
                                glyph[3] * scale, glyph[4] * scale,
                                glyph[8], glyph[9], glyph[10], glyph[11])
                        end
                        x = x + glyph[7] * scale
                    else
                        x = x + height * MISS_ADV
                    end
                else
                    local padding = height * 0.12
                    DrawImage(nil, x + padding * 0.5, top + padding,
                        height * MISS_ADV - padding, height - padding * 2)
                    x = x + height * MISS_ADV
                end
            end
        end

        --[[
            PoB標準の文字列描画関数を日本語対応版へ差し替える。
        ]]--
        function DrawString(left, top, align, height, font, text)
            ctx.pollMenuKey()
            if not ctx.unicodeFixed and _G.main then
                ctx.unicodeFixed = true
                pcall(ctx.fixUnicode)
            end
            local translated, layout = resolve(ctx, text)
            if not layout then
                return originalDrawString(left, top, align, height, font, translated)
            end
            local y = top
            for i = 1, #layout do
                drawLine(layout[i], left, y, align, height, font)
                y = y + height
            end
        end

        --[[
            翻訳後の文字列幅を返す。
        ]]--
        function DrawStringWidth(height, font, text)
            local translated, layout = resolve(ctx, text)
            if not layout then
                return originalDrawStringWidth(height, font, translated)
            end
            local width = 0
            for i = 1, #layout do
                width = math.max(width, lineWidth(layout[i], height, font))
            end
            return width
        end

        --[[
            翻訳後の文字列からカーソル位置に対応するバイト位置を返す。
        ]]--
        function DrawStringCursorIndex(height, font, text, cursorX, cursorY)
            local translated, layout = resolve(ctx, text)
            if not layout then
                return originalDrawStringCursorIndex(height, font, translated, cursorX, cursorY)
            end

            local lineIndex = math.max(1, math.min(#layout, math.floor(cursorY / height) + 1))
            local face = ctx.pickFace(height)
            local glyphs = face.glyphs
            local scale = height / face.unitH
            local byteIndex = 1
            for i = 1, lineIndex - 1 do
                for _, token in ipairs(layout[i]) do
                    byteIndex = byteIndex
                        + (token[1] == "jp" and 3 or (token[1] == "miss" and 3 or #token[2]))
                end
                byteIndex = byteIndex + 1
            end

            local x = 0
            for _, token in ipairs(layout[lineIndex]) do
                local kind = token[1]
                if kind == "esc" then
                    byteIndex = byteIndex + #token[2]
                elseif kind == "run" then
                    local runWidth = originalDrawStringWidth(height, font, token[2])
                    if x + runWidth >= cursorX then
                        local inner = originalDrawStringCursorIndex(
                            height, font, token[2], cursorX - x, 0)
                        return byteIndex + inner - 1
                    end
                    x = x + runWidth
                    byteIndex = byteIndex + #token[2]
                else
                    local glyph = kind == "jp" and glyphs[token[2]] or nil
                    local advance = glyph and glyph[7] * scale or height * MISS_ADV
                    if x + advance / 2 >= cursorX then
                        return byteIndex
                    end
                    x = x + advance
                    byteIndex = byteIndex + 3
                end
            end
            return byteIndex
        end

        return true
    end

    --[[
        レイアウト処理を準備し、描画APIへ接続する。
    ]]--
    function Draw.initialize(ctx)
        return createLayout(ctx) and installApiHooks(ctx)
    end
end

return install
