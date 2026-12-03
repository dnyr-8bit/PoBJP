--[[
    PoB本体更新時に再適用する日本語化パッチの定義。
    installer/patches/gen_patch_manifest.py が自動生成する。直接編集しないこと。
]]--

return {
    marker = "-- JP-HOOK",
    backupSuffix = ".jpbak",
    patches = {
        {
            path = "Launch.lua",
            apply = {
                {
                    find =
                        "function launch:OnInit()",
                    replace =
                        "function launch:OnInit()\n\tpcall(LoadModule, \"JPHook\") -- JP-HOOK",
                },
            },
        },
        {
            path = "UpdateCheck.lua",
            apply = {
                {
                    find =
                        "\t\t\tlocal content = file:read(\"*a\")\n\t\t\tfile:close()",
                    replace =
                        "\t\t\tlocal content = file:read(\"*a\")\n\t\t\tfile:close()\n\t\t\tif content:find(\"-- JP-HOOK\", 1, true) then -- JP-HOOK\n\t\t\t\tcontent = content:gsub(\"[^\\n]*\"..(\"%-%- JP%-HOOK\")..\"[^\\n]*\\n?\", \"\") -- JP-HOOK-IGNORE\n\t\t\tend -- JP-HOOK",
                },
            },
        },
        {
            path = "Modules/Main.lua",
            apply = {
                {
                    find =
                        "\tfunction main:WrapString(str, height, width)\n\t\twipeTable(wrapTable)",
                    replace =
                        "\tfunction main:WrapString(str, height, width)\n\t\twipeTable(wrapTable)\n\t\tif JpTranslate then str = JpTranslate(str) end -- JP-HOOK\n\t\tif str:find(\"[\\128-\\255]\") then -- JP-HOOK: \230\151\165\230\156\172\232\170\158\227\129\175\230\150\135\229\173\151\229\185\133\227\131\153\227\131\188\227\130\185\227\129\167\230\138\152\227\130\138\232\191\148\227\129\153\n\t\t\tlocal line, i, n = \"\", 1, #str -- JP-HOOK\n\t\t\twhile i <= n do -- JP-HOOK\n\t\t\t\tlocal b = str:byte(i) -- JP-HOOK\n\t\t\t\tlocal clen = b < 0x80 and 1 or (b < 0xE0 and 2 or (b < 0xF0 and 3 or 4)) -- JP-HOOK\n\t\t\t\tlocal ch = str:sub(i, i + clen - 1) -- JP-HOOK\n\t\t\t\tif ch == \"\\n\" then -- JP-HOOK\n\t\t\t\t\tt_insert(wrapTable, line); line = \"\" -- JP-HOOK\n\t\t\t\telseif DrawStringWidth(height, \"VAR\", line .. ch) > width and line ~= \"\" then -- JP-HOOK\n\t\t\t\t\tt_insert(wrapTable, line); line = ch -- JP-HOOK\n\t\t\t\telse -- JP-HOOK\n\t\t\t\t\tline = line .. ch -- JP-HOOK\n\t\t\t\tend -- JP-HOOK\n\t\t\t\ti = i + clen -- JP-HOOK\n\t\t\tend -- JP-HOOK\n\t\t\tt_insert(wrapTable, line) -- JP-HOOK\n\t\t\treturn wrapTable -- JP-HOOK\n\t\tend -- JP-HOOK",
                },
            },
        },
        {
            path = "Classes/EditControl.lua",
            apply = {
                {
                    find =
                        "\t\t\tif not ((main and main.unicode) or _G.JpTranslate) then text = text:gsub(\"[\\128-\\255]\",\"?\") end -- JP-HOOK",
                    replace =
                        "\t\t\ttext = text:gsub(\"[\\128-\\255]\",\"?\")",
                    optional = true,
                },
                {
                    find =
                        "\t\t\tif not (main and main.unicode) then text = text:gsub(\"[\\128-\\255]\",\"?\") end -- JP-HOOK",
                    replace =
                        "\t\t\ttext = text:gsub(\"[\\128-\\255]\",\"?\")",
                    optional = true,
                },
                {
                    find =
                        "\tself.filter = filter or ((main.unicode or _G.JpTranslate) and \"%c\" or \"^%w%p \") -- JP-HOOK",
                    replace =
                        "\tself.filter = filter or (main.unicode and \"%c\" or \"^%w%p \")",
                    optional = true,
                },
                {
                    find =
                        "\t\t\ttext = text:gsub(\"[\\128-\\255]\",\"?\")",
                    replace =
                        "\t\t\tif (main and main.unicode) or _G.JpTranslate then -- JP-HOOK\n\t\t\telse -- JP-HOOK\n\t\t\ttext = text:gsub(\"[\\128-\\255]\",\"?\")\n\t\t\tend -- JP-HOOK",
                },
                {
                    find =
                        "\tself.filter = filter or (main.unicode and \"%c\" or \"^%w%p \")",
                    replace =
                        "\tself.filter = filter or (main.unicode and \"%c\" or \"^%w%p \")\n\tif _G.JpTranslate and self.filter == \"^%w%p \" then self.filter = \"%c\" end -- JP-HOOK",
                },
            },
        },
        {
            path = "Modules/Common.lua",
            apply = {
                {
                    find =
                        "\t\t:gsub(\"[\\128-\\255]\", _G.JpTranslate and \"%0\" or \"?\") -- JP-HOOK",
                    replace =
                        "\t\t:gsub(\"[\\128-\\255]\", \"?\")",
                    optional = true,
                },
                {
                    find =
                        "function sanitiseText(text)\n\tif not text then return nil end",
                    replace =
                        "function sanitiseText(text)\n\tif not text then return nil end\n\tif text and _G.JpTranslate and text:find(\"[\\128-\\255<]\") then return (text:gsub(\"%b<>\", \"\"):gsub(\"\\226\\128\\144\", \"-\"):gsub(\"\\226\\128\\145\", \"-\"):gsub(\"\\226\\128\\146\", \"-\"):gsub(\"\\226\\128\\147\", \"-\"):gsub(\"\\226\\128\\148\", \"-\"):gsub(\"\\226\\128\\149\", \"-\"):gsub(\"\\226\\136\\146\", \"-\"):gsub(\"\\195\\164\", \"a\"):gsub(\"\\195\\182\", \"o\")) end -- JP-HOOK",
                },
            },
        },
    },
}
