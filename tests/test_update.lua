--[[
    辞書更新フォーマット (JPUpdateFormat.lua) の回帰テスト。
    PoBと同じLuaJITで実行すること (tests/run_tests.ps1 が起動する)。
]]--

local Format = dofile("runtime/JPUpdateFormat.lua")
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

-- sha256の既知ベクタ。LuaJITのbitライブラリが前提のため必ず存在する。
assert(Format.sha256, "LuaJIT環境なのに sha256 が無効です")
eq(Format.sha256(""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256 empty")
eq(Format.sha256("abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256 abc")
eq(Format.sha256("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "sha256 2blocks")
eq(Format.sha256(string.rep("a", 1000)),
    "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3", "sha256 1000a")

-- エスケープの往復と不正エスケープの拒否。
eq(Format.unescapeField(Format.escapeField("a\tb\\c\nd\re")), "a\tb\\c\nd\re", "escape roundtrip")
eq(Format.unescapeField("bad\\x"), nil, "invalid escape rejected")
eq(Format.unescapeField("trailing\\"), nil, "trailing backslash rejected")

-- パターン検証。
eq((Format.validatePattern("^(%d+)%% more$", "%1%%上昇")), true, "valid pattern")
eq((Format.validatePattern("(%d+", "%1")), false, "unfinished capture rejected")
eq((Format.validatePattern("^(%d+)$", "%2")), false, "capture overflow rejected")
eq((Format.validatePattern("plain", "%1")), true, "whole-match %1 allowed")
eq((Format.validatePattern("x", "%z")), false, "invalid replacement escape rejected")

-- パッケージの直列化と厳格な再解析。
local samplePackage = {
    version = "2026.07.21.1",
    ui = {
        exact = {
            ["Save\tAs"] = "別名\n保存",
            ["Notes"] = "ノート",
            ["Back\\slash"] = "円記号\\",
        },
        patterns = { { "^(%d+)%% more$", "%1%%上昇" } },
        preferManual = { ["Cold"] = true },
    },
    words = {
        prefix = { ["Agony"] = "苦悶" },
        suffix = { ["Doom"] = "破滅" },
    },
    game = {
        exact = { ["Barrage"] = "バラージ" },
        statmap = { ["Adds # Fire Damage"] = "#の火ダメージを追加する" },
    },
}
local text = assert(Format.serializePackage(samplePackage))
local parsed, parseErr = Format.parsePackage(text)
assert(parsed, parseErr)
eq(parsed.version, "2026.07.21.1", "package version")
eq(parsed.ui.exact["Save\tAs"], "別名\n保存", "tab/newline value roundtrip")
eq(parsed.ui.exact["Back\\slash"], "円記号\\", "backslash roundtrip")
eq(parsed.ui.patterns[1][2], "%1%%上昇", "pattern roundtrip")
eq(parsed.ui.preferManual["Cold"], true, "preferManual roundtrip")
eq(parsed.words.suffix["Doom"], "破滅", "words roundtrip")
eq(parsed.game.exact["Barrage"], "バラージ", "game exact roundtrip")
eq(parsed.game.statmap["Adds # Fire Damage"], "#の火ダメージを追加する", "statmap roundtrip")

-- 直列化の決定性 (sha256を安定させるための要件)。
eq(Format.serializePackage(samplePackage), text, "deterministic output")

-- 不正なデータの拒否。ダウンロード内容は決して実行されず、ここで弾かれる。
eq((Format.parsePackage(text:sub(1, #text - 6))), nil, "truncated rejected")
eq((Format.parsePackage("#POBJP-DICT 9\n#END\n")), nil, "unknown magic rejected")
eq((Format.parsePackage(text:gsub("\n", "\r\n"))), nil, "CRLF rejected")
eq((Format.parsePackage(
    "#POBJP-DICT 2\n#version=1\n[ui.exact]\na\tb\na\tc\n#END\n")), nil, "duplicate key rejected")
eq((Format.parsePackage(
    "#POBJP-DICT 2\n#version=1\n[ui.exact]\na\tb\n[ui.patterns]\n(%d\t%1\n#END\n")),
    nil, "bad pattern rejected")
eq((Format.parsePackage(
    "#POBJP-DICT 2\n#version=1\nreturn os.execute('calc')\n#END\n")), nil, "code-like line rejected")

eq((Format.parsePackage(
    "#POBJP-DICT 2\n#version=1\n[future.section]\nwhatever\n#END\n")),
    nil, "unknown section rejected")
eq((Format.parsePackage(
    "#POBJP-DICT 2\n#version=1\n[ui.exact]\na\tb\n[ui.exact]\nc\td\n#END\n")),
    nil, "duplicate section rejected")
eq((Format.parsePackage(string.rep("a", Format.MAX_BYTES + 1))), nil, "oversized package rejected")

-- バージョン比較。
eq(Format.isNewer("2026.07.22", "2026.07.21.1"), true, "date newer")
eq(Format.isNewer("2026.07.21", "2026.07.21.1"), false, "rev newer kept")
eq(Format.isNewer("2026.7.21", "2026.07.21"), false, "zero padding equal")
eq(Format.compareVersions("2.57", "2.6"), 1, "numeric not lexicographic")

-- バージョンファイル形式。
local versionInfo = assert(Format.parseKeyValues(
    "#POBJP-VER 1\ndata=pobjp_dictionary_v2.dat\nminhook=1.2.0\nsha256=00ff\nsize=123\nversion=2026.07.21\n",
    Format.MAGIC_VER))
eq(versionInfo.data, "pobjp_dictionary_v2.dat", "version file data")
eq((Format.parseKeyValues("#POBJP-VER 1\nsize=1\nsize=2\n", Format.MAGIC_VER)),
    nil, "duplicate metadata rejected")
eq(versionInfo.minhook, "1.2.0", "version file minhook")
eq((Format.parseKeyValues("#POBJP-VER 1\nbad line\n", Format.MAGIC_VER)), nil, "bad kv rejected")

-- ==================== 更新フローの結合テスト ====================
-- 偽のlaunch.DownloadPageを用意し、確認→取得→検証→保存→適用の
-- 一連の流れをJPHookUpdate.luaの実装そのままで検証する。

-- テストが作るローカルファイルを掃除する (実行前後の両方で行う)。
os.remove("PoBJPDictionary.dat")
os.remove("PoBJPDictionary.state")

local remoteBase = "https://example.invalid/release/"
local remoteFiles = {}
local requestedUrls = {}
_G.launch = { subScripts = {} }
launch.DownloadPage = function(self, url, callback, params)
    requestedUrls[#requestedUrls + 1] = url
    local body = remoteFiles[url]
    if body then
        callback({ body = body }, nil)
    else
        callback(nil, "404 not found")
    end
end

local reloadCount = 0
_G.JpTranslateReload = function(dict)
    reloadCount = reloadCount + 1
end
_G.JpResetReverse = function()
end

--[[
    ファイルの存在を確認し、開いたハンドルを必ず閉じる。
]]--
local function fileExists(path)
    local file = io.open(path, "rb")
    if file then
        file:close()
    end
    return file ~= nil
end

--[[
    JPHookUpdate.luaへ渡す最小限の偽JpHook名前空間を作成する。
]]--
local function makeFakeHook()
    return {
        Update = {},
        Dict = {
            applyUi = function(ctx, dict)
                ctx.exact = dict.exact
                ctx.patterns = dict.patterns
                ctx.preferManual = dict.preferManual
            end,
            applyGame = function(ctx, game)
                ctx.gameExact, ctx.statmap = game.exact, game.statmap
            end,
            applyWords = function(ctx, words)
                ctx.wordsPrefix, ctx.wordsSuffix = words.prefix, words.suffix
            end,
        },
        tryLoadModule = function(name, expectedType)
            local ok, value = pcall(dofile, "runtime/" .. name .. ".lua")
            if not ok then
                return false, nil, tostring(value)
            end
            return true, value
        end,
    }
end

--[[
    偽サーバへ配置する辞書パッケージとバージョン情報を作成する。
]]--
local function publishRemote(version, exact, tamperHash, exeVersion)
    local uiExact = {}
    for index = 1, 100 do uiExact["UI" .. index] = "表示" .. index end
    for key, value in pairs(exact) do uiExact[key] = value end
    local prefixes = {}
    for index = 1, 10 do prefixes["Prefix" .. index] = "接頭辞" .. index end
    prefixes["Agony"] = "苦悶" .. version
    local gameExact, statmap = {}, {}
    for index = 1, 1200 do
        gameExact["GameName" .. index] = "ゲーム名" .. index .. string.rep("あ", 20)
        statmap["Stat " .. index .. " #"] = "統計" .. index .. " #" .. string.rep("い", 20)
    end
    local body = assert(Format.serializePackage({
        version = version,
        ui = { exact = uiExact, patterns = {}, preferManual = {} },
        words = { prefix = prefixes, suffix = {} },
        game = { exact = gameExact, statmap = statmap },
    }))
    local digest = Format.sha256(body)
    if tamperHash then
        digest = digest:gsub("^....", "0000")
    end
    local versionLines = {
        "#POBJP-VER 1",
        "data=pobjp_dictionary_v2.dat",
        "minhook=1.2.0",
        "sha256=" .. digest,
        "size=" .. #body,
        "version=" .. version,
    }
    if exeVersion then
        versionLines[#versionLines + 1] = "exever=" .. exeVersion
    end
    remoteFiles[remoteBase .. "pobjp_dictionary_v2.dat"] = body
    remoteFiles[remoteBase .. "pobjp_dictionary_version.txt"] = table.concat(versionLines, "\n") .. "\n"
end

--[[
    偽の実行コンテキストを作成し、更新コンポーネントを初期化する。
]]--
local function makeContext()
    local hook = makeFakeHook()
    local install = dofile("runtime/JPHookUpdate.lua")
    install(hook)
    local ctx = {
        version = "1.2.0",
        updateBase = remoteBase,
        releasePage = remoteBase,
        pollMenuKey = function()
        end,
        clearLayoutCache = function()
        end,
        wordsPrefix = { ["Old"] = "旧" },
        wordsSuffix = {},
    }
    hook.Update.install(ctx)
    return ctx, hook
end

-- 初回更新: 新バージョンの取得と適用、ファイル保存を確認する。
publishRemote("9000.1", { ["Hello"] = "こんにちは" })
local ctx = makeContext()
eq(ctx.updateConfigured, true, "configured with test base")
local resultOk, resultMsg
ctx.checkDictUpdate(function(ok, message)
    resultOk, resultMsg = ok, message
end)
eq(resultOk, true, "update applied: " .. tostring(resultMsg))
eq(ctx.dictVersion, "9000.1", "dict version applied")
eq(ctx.exact and ctx.exact["Hello"], "こんにちは", "exact applied")
eq(ctx.wordsPrefix["Agony"], "苦悶9000.1", "words replaced in place")
eq(ctx.wordsPrefix["Old"], nil, "old words cleared")
assert(reloadCount > 0, "JpTranslateReload called")
eq(ctx.gameExact["GameName1"] ~= nil, true, "game dictionary applied")
eq(ctx.statmap["Stat 1 #"] ~= nil, true, "statmap applied")
assert(fileExists("PoBJPDictionary.dat"), "data file saved")
assert(fileExists("PoBJPDictionary.state"), "state file saved")

-- 再起動相当: 保存済みパッケージを適用し、直前に確認済みでも
-- 起動ごとの自動確認を1回行うことを確認する。
local ctxRestart, hookRestart = makeContext()
eq(ctxRestart.dictVersion, "9000.1", "local package applied on startup")
eq(ctxRestart.enabled, true, "display translation defaults enabled")
eq(ctxRestart.itemImportEnabled, true, "item import defaults enabled")
requestedUrls = {}
for _ = 1, 60 do hookRestart.Update.poll(ctxRestart) end
eq(#requestedUrls, 1, "startup checks metadata despite recent lastcheck")
eq(requestedUrls[1], remoteBase .. "pobjp_dictionary_version.txt", "startup metadata URL")
hookRestart.Update.poll(ctxRestart)
eq(#requestedUrls, 1, "startup automatic check runs only once per process")

-- 表示翻訳と日本語アイテム取込の設定が再起動後も保持されること。
ctxRestart.enabled = false
ctxRestart.itemImportEnabled = false
ctxRestart.savePreferences()
local ctxPreferences = makeContext()
eq(ctxPreferences.enabled, false, "display translation preference persisted")
eq(ctxPreferences.itemImportEnabled, false, "item import preference persisted")
ctxRestart.enabled = true
ctxRestart.itemImportEnabled = true
ctxRestart.savePreferences()

-- 最新状態: 同じバージョンなら再取得しないことを確認する。
resultOk, resultMsg = nil, nil
ctxRestart.checkDictUpdate(function(ok, message)
    resultOk, resultMsg = ok, message
end)
eq(resultOk, true, "up to date check")
eq(resultMsg and resultMsg:find("最新", 1, true) ~= nil, true, "up to date message")

-- 改ざん検知: sha256不一致のデータは拒否され、適用済み版が保たれる。
publishRemote("9000.2", { ["Evil"] = "不正" }, true)
resultOk, resultMsg = nil, nil
ctxRestart.checkDictUpdate(function(ok, message)
    resultOk, resultMsg = ok, message
end)
eq(resultOk, false, "tampered data rejected")
eq(ctxRestart.dictVersion, "9000.1", "version kept after rejection")

-- フック更新後: 旧フックで取得した保存済み辞書は破棄される。
local staleState = assert(io.open("PoBJPDictionary.state", "wb"))
staleState:write("#POBJP-STATE 1\nauto=1\nhook=2.56\nlastcheck=0\nversion=9000.1\n")
staleState:close()
local ctxStale = makeContext()
eq(ctxStale.dictVersion, nil, "stale package discarded")
eq(fileExists("PoBJPDictionary.dat"), false, "stale data file removed")

-- 本体exeの新版通知: 確認ポップアップは新しい版ごとに一度だけ表示され、
-- 承認するとダウンロードページをブラウザで開く (DLは行わない)。
local confirmCount = 0
local confirmAction = nil
_G.main = {
    OpenConfirmPopup = function(self, title, message, label, onConfirm)
        confirmCount = confirmCount + 1
        confirmAction = onConfirm
    end,
}
local openedUrls = {}
_G.OpenURL = function(url)
    openedUrls[#openedUrls + 1] = url
end

publishRemote("9000.3", { ["Hello"] = "こんにちは3" }, false, "9.99")
local ctxExe = makeContext()
resultOk, resultMsg = nil, nil
ctxExe.checkDictUpdate(function(ok, message)
    resultOk, resultMsg = ok, message
end)
eq(resultOk, true, "dict updated alongside exe notice")
eq(ctxExe.exeUpdateVersion, "9.99", "exe update detected")
eq(resultMsg and resultMsg:find("v9.99", 1, true) ~= nil, true, "exe notice in message")
eq(confirmCount, 1, "confirm popup shown once")
assert(confirmAction, "confirm action captured")
confirmAction()
eq(openedUrls[1], "https://example.invalid/release/", "release page opened")

-- 再起動相当: 同じexe版は再通知しない (dismissedexeが永続化される)。
local ctxExe2 = makeContext()
resultOk = nil
ctxExe2.checkDictUpdate(function(ok, message)
    resultOk = ok
end)
eq(resultOk, true, "second check ok")
eq(ctxExe2.exeUpdateVersion, "9.99", "exe version still exposed for menu")
eq(confirmCount, 1, "no repeated popup for same exe version")

-- 保存後のローカル改ざんは、状態ファイルに記録したハッシュで検出して破棄する。
local tampered = assert(io.open("PoBJPDictionary.dat", "ab"))
tampered:write("tampered")
tampered:close()
local ctxTampered = makeContext()
eq(ctxTampered.dictVersion, nil, "tampered local package not applied")
eq(fileExists("PoBJPDictionary.dat"), false, "tampered local package removed")

os.remove("PoBJPDictionary.dat")
os.remove("PoBJPDictionary.state")

print(fails == 0 and "\nALL_UPDATE_TESTS_PASSED (LuaJIT)" or ("\nFAILURES: " .. fails))
os.exit(fails == 0 and 0 or 1)
