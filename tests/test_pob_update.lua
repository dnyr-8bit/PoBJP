--[[
    PoB本体更新時のパッチ再適用 (JPHookPoBUpdate.lua) の回帰テスト。
    tests/run_tests.ps1 から src をカレントにして実行する。
]]--

local fails = 0

--[[
    実測値と期待値を比較し、不一致なら失敗として記録する。
]]--
local function eq(actual, expected, label)
    if actual ~= expected then
        fails = fails + 1
        print(string.format("FAIL %s: got %s, want %s", label, tostring(actual), tostring(expected)))
    end
end

--[[
    ファイル全体を読み込む。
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
    ファイル全体を書き込む。
]]--
local function writeFile(path, content)
    local file = assert(io.open(path, "wb"))
    file:write(content)
    file:close()
end

--[[
    PoB本体の UpdateCheck と同じ規則でマーカー行を除去する。
]]--
local function stripMarker(content)
    return (content:gsub("[^\n]*" .. ("%-%- JP%-HOOK") .. "[^\n]*\n?", ""))
end

local JpHook = { PoBUpdate = {} }

--[[
    PoBの LoadModule の代わりに runtime 配下のファイルを読み込む。
]]--
function JpHook.tryLoadModule(name)
    local ok, value = pcall(dofile, "runtime/" .. name .. ".lua")
    return ok, value
end

dofile("runtime/JPHookPoBUpdate.lua")(JpHook)
local PoBUpdate = JpHook.PoBUpdate
local defs = dofile("runtime/JPPatchDefs.lua")

-- 作業フォルダを用意する。
local root = (os.getenv("TEMP") or ".") .. "/pobjp_test_" .. tostring(os.time())
os.execute('mkdir "' .. root:gsub("/", "\\") .. '\\Update" 2>nul')
os.execute('mkdir "' .. root:gsub("/", "\\") .. '\\Modules" 2>nul')
os.execute('mkdir "' .. root:gsub("/", "\\") .. '\\Classes" 2>nul')

-- 各パッチ対象について公式版を模したファイルを作り、更新操作を書く。
local ops, originals = {}, {}
for index, patch in ipairs(defs.patches) do
    local body = {}
    for _, operation in ipairs(patch.apply) do
        if not operation.optional then
            body[#body + 1] = operation.find
        end
    end
    local original = "-- header " .. index .. "\r\n" .. table.concat(body, "\n-- mid\n") .. "\nreturn true\n"
    local source = root .. "/Update/" .. patch.path:gsub("/", "{slash}")
    writeFile(source, original)
    originals[patch.path] = { source = source, content = original }
    ops[#ops + 1] = string.format('move "%s" "%s/%s"', source, root, patch.path)
end
-- パッチ対象外のファイルは変更しない。
local otherSource = root .. "/Update/Other.lua"
writeFile(otherSource, "function launch:OnInit()\n")
ops[#ops + 1] = string.format('move "%s" "%s/Other.lua"', otherSource, root)
-- パッチできない新版では古いバックアップを削除する。
local staleSource = root .. "/Update/Launch2.lua"
writeFile(root .. "/Modules/Data.lua.jpbak", "stale")
writeFile(staleSource, "nothing to patch\n")
ops[#ops + 1] = string.format('move "%s" "%s/Modules/Data.lua"', staleSource, root)
writeFile(root .. "/Update/opFile.txt", table.concat(ops, "\n"))

local count = PoBUpdate.prepareUpdate(defs, root .. "/Update/opFile.txt")
eq(count, #defs.patches, "patched file count")

for _, patch in ipairs(defs.patches) do
    local info = originals[patch.path]
    local patched = readFile(info.source)
    eq(patched:find("-- JP-HOOK", 1, true) ~= nil, true, patch.path .. " has marker")
    eq(stripMarker(patched), info.content:gsub("\r\n", "\n"), patch.path .. " strips to official")
    eq(readFile(root .. "/" .. patch.path .. defs.backupSuffix), info.content, patch.path .. " backup")
    local again = PoBUpdate.applyOperations(patched, patch.apply)
    eq(again, patched, patch.path .. " idempotent")
end
eq(readFile(otherSource), "function launch:OnInit()\n", "non-target untouched")
eq(readFile(root .. "/Modules/Data.lua.jpbak"), "stale", "unrelated backup untouched")
eq(PoBUpdate.findPatch(defs, "C:\\PoB\\Modules\\Main.lua").path, "Modules/Main.lua", "backslash path")
eq(PoBUpdate.findPatch(defs, "C:/PoB/XLaunch.lua"), nil, "suffix must be whole name")
eq(PoBUpdate.prepareUpdate(defs, root .. "/Update/missing.txt"), 0, "missing op file")

-- launch:ApplyUpdate のラップは元の処理を必ず呼ぶ。
local called
_G.launch = {
    ApplyUpdate = function(self, mode)
        called = mode
    end,
}
eq(PoBUpdate.install({}), true, "install")
local wrapped = launch.ApplyUpdate
launch:ApplyUpdate("normal")
eq(called, "normal", "original ApplyUpdate called")
PoBUpdate.install({})
eq(launch.ApplyUpdate, wrapped, "install is idempotent")

os.execute('rmdir /s /q "' .. root:gsub("/", "\\") .. '"')

if fails > 0 then
    print(string.format("pob update tests: %d failed", fails))
    os.exit(1)
end
print("pob update tests: OK")
