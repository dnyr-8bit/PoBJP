--[[
    日本語フォントのグリフ情報と画像を管理する。
]]--

--[[
    フォントコンポーネントを共有名前空間へ登録する。
]]--
local function install(JpHook)
    local Font = JpHook.Font

    --[[
        生成済みのグリフ情報を読み込み、描画用の座標を計算する。
    ]]--
    local function loadFaces(ctx)
        local ok, glyphData = JpHook.tryLoadModule("JPGlyphs", "table")
        if not ok then
            return false
        end

        if type(glyphData.faces) == "table" and #glyphData.faces > 0 then
            ctx.faces = glyphData.faces
        elseif glyphData.glyphs and glyphData.unitH then
            -- 旧形式のアトラスはフェイス配列を持たないため、ここで補う。
            ctx.faces = { {
                size = glyphData.unitH,
                file = "JPFont.png",
                texW = glyphData.texW,
                texH = glyphData.texH,
                unitH = glyphData.unitH,
                ascent = glyphData.ascent,
                glyphs = glyphData.glyphs,
            } }
        else
            return false
        end

        table.sort(ctx.faces, function(a, b)
            return a.unitH < b.unitH
        end)
        for _, face in ipairs(ctx.faces) do
            local texW, texH = face.texW, face.texH
            for _, glyph in pairs(face.glyphs) do
                glyph[8], glyph[9] = glyph[1] / texW, glyph[2] / texH
                glyph[10], glyph[11] =
                    (glyph[1] + glyph[3]) / texW, (glyph[2] + glyph[4]) / texH
            end
        end
        ctx.baseGlyphs = ctx.faces[#ctx.faces].glyphs
        return true
    end

    --[[
        文字高に合うフェイスとアトラス画像を返す関数を登録する。
    ]]--
    local function createAccessors(ctx)
        ctx.faceForH = {}
        ctx.pickFace = function(height)
            local face = ctx.faceForH[height]
            if face then
                return face
            end

            face = ctx.faces[#ctx.faces]
            for i = 1, #ctx.faces do
                if ctx.faces[i].unitH >= height then
                    face = ctx.faces[i]
                    break
                end
            end
            ctx.faceForH[height] = face
            return face
        end

        ctx.getAtlas = function(face)
            if face.img == nil then
                local loaded, image = pcall(function()
                    local handle = NewImageHandle()
                    handle:Load(face.file, "CLAMP")
                    return handle
                end)
                face.img = loaded and image or false
                if _G.ConPrintf then
                    ConPrintf("JPHook: atlas %s (%dpx) %s", face.file, face.size,
                        face.img and "loaded" or "FAILED")
                end
            end
            return face.img
        end
    end

    --[[
        フォント情報を読み込み、描画用アクセサを準備する。
    ]]--
    function Font.initialize(ctx)
        if not loadFaces(ctx) then
            if _G.ConPrintf then
                ConPrintf("JPHook: フォントアトラス未生成です。インストーラから更新してください (日本語は?表示になります)")
            end
            return false
        end
        createAccessors(ctx)
        return true
    end
end

return install
