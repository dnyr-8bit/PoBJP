--[[
    UI辞書、語彙、ゲーム辞書を更新パッケージ (データ形式) へ書き出す。

    使い方: luajit tools/dump_dict.lua <リポジトリルート> <バージョン> <出力先>

    PoBの実行環境はLuaJITであるため、このツールも必ずLuaJITで実行し、
    書き出した直後に同じパーサで再解析して往復一致を検証する。
]]--

local root, version, outPath, gamePath = ...
if not (root and version and outPath and gamePath) then
    io.stderr:write("使い方: luajit tools/dump_dict.lua <root> <version> <out> <JPGameDict.lua>\n")
    os.exit(2)
end

local Format = dofile(root .. "/src/runtime/JPUpdateFormat.lua")
local dict = dofile(root .. "/src/dictionaries/JPDict.lua")
local words = dofile(root .. "/src/dictionaries/JPWords.lua")
local game = dofile(gamePath)

assert(type(dict) == "table" and type(dict.exact) == "table", "JPDict.lua の形式が不正です")
assert(type(words) == "table" and type(words.prefix) == "table", "JPWords.lua の形式が不正です")
assert(type(game) == "table" and type(game.exact) == "table"
    and type(game.statmap) == "table", "JPGameDict.lua の形式が不正です")

local package = {
    version = version,
    ui = {
        exact = dict.exact,
        patterns = dict.patterns or {},
        preferManual = dict.preferManual or {},
    },
    words = {
        prefix = words.prefix,
        suffix = words.suffix or {},
    },
    game = {
        exact = game.exact,
        statmap = game.statmap,
    },
}

local text, serializeErr = Format.serializePackage(package)
if not text then
    io.stderr:write("直列化に失敗: " .. serializeErr .. "\n")
    os.exit(1)
end

--[[
    テーブルの要素数を数える。
]]--
local function countKeys(map)
    local count = 0
    for _ in pairs(map) do
        count = count + 1
    end
    return count
end

-- 往復検証: 書き出した内容を厳格パーサへ通し、件数の一致を確認する。
local parsed, parseErr = Format.parsePackage(text)
if not parsed then
    io.stderr:write("往復検証に失敗: " .. parseErr .. "\n")
    os.exit(1)
end
assert(countKeys(parsed.ui.exact) == countKeys(package.ui.exact), "exact の件数が一致しません")
assert(#parsed.ui.patterns == #package.ui.patterns, "patterns の件数が一致しません")
assert(countKeys(parsed.ui.preferManual) == countKeys(package.ui.preferManual),
    "preferManual の件数が一致しません")
assert(countKeys(parsed.words.prefix) == countKeys(package.words.prefix), "prefix の件数が一致しません")
assert(countKeys(parsed.words.suffix) == countKeys(package.words.suffix), "suffix の件数が一致しません")
assert(countKeys(parsed.game.exact) == countKeys(package.game.exact), "game.exact の件数が一致しません")
assert(countKeys(parsed.game.statmap) == countKeys(package.game.statmap), "game.statmap の件数が一致しません")
local complete, completeErr = Format.validateComplete(parsed)
assert(complete, completeErr)

local out = assert(io.open(outPath, "wb"))
out:write(text)
out:close()

print(string.format(
    "辞書パッケージ生成: %s (UI %d / patterns %d / preferManual %d / prefix %d / suffix %d / game %d / statmap %d, %d bytes)",
    version, countKeys(package.ui.exact), #package.ui.patterns,
    countKeys(package.ui.preferManual), countKeys(package.words.prefix),
    countKeys(package.words.suffix), countKeys(package.game.exact),
    countKeys(package.game.statmap), #text))
