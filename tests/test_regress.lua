--[[
    PoBと同じLuaJIT環境で翻訳、描画、逆変換の回帰テストを実行する。
]]--

package.path = "./runtime/?.lua;./dictionaries/?.lua;" .. package.path
local testGame = {
    exact = {
        ["Storm Brand"] = "ストームブランド",
        ["Coral Ring"] = "珊瑚の指輪",
        ["Ghoul Bite"] = "グールの咬傷",
        ["Dusk Regalia"] = "黄昏のレガリア",
        ["Consecrated Ground"] = "神聖領域",
        ["Rage Vortex"] = "レイジヴォーテックス",
        ["Players have 20% less Armour"] = "全てのプレイヤーのアーマーが20%低下する",
        ["Chemist's"] = "化学者の",
        ["of Staunching"] = "止血の",
        ["Quicksilver Flask"] = "水銀のフラスコ",
        ["Shield Charge"] = "シールドチャージ",
        ["COLD"] = "冷たい",
        ["DEXTERITY"] = "器用さ",
        ["An arcane pattern, secrets bound. Blind truth splinters with lies abound."] = "神秘の模様に縛られし秘密。嘘の前に砕ける光りなき真実。",
        ["Influence"] = "影響力",
        ["Crusader"] = "聖戦士",
    },
    statmap = {
        ["+60 to maximum Life"] = "最大ライフ +60",
        ["Every 4 seconds, Regenerate 100% of Life over one second"] = "4秒ごとにライフの100%を1秒かけて自動回復する",
        ["(40-60)% increased Duration of Ailments of types you haven't inflicted Recently"] = "直近付与していない種類の状態異常の持続時間が(40-60)%増加する",
        ["12% increased Explicit Defence Modifier magnitudes"] = "明示防御力モッドの強さが12%増加する",
        ["+2 to Level of Socketed Area of Effect Gems"] = "ソケットされた効果範囲ジェムのレベル +2",
        ["+55 to Intelligence"] = "知性 +55",
        ["+112 to maximum Energy Shield"] = "最大エナジーシールド +112",
    },
}

--[[
    テスト用の最小グリフ辞書を作成する。
]]--
local function testGlyphs()
    local glyphs = {}
    for codepoint = 0x3000, 0x9fff do
        glyphs[codepoint] = {0, 0, 1, 1, 0, 0, 1, 0, 0, 1, 1}
    end
    return {
        unitH = 24,
        texW = 1,
        texH = 1,
        glyphs = glyphs,
    }
end

--[[
    テスト対象のモジュールを実ファイルまたは代替データから読み込む。
]]--
function LoadModule(name)
    if name == "JPGlyphs" and not io.open("JPGlyphs.lua", "r") then
        return testGlyphs()
    end
    if name == "JPGameDict" and not io.open("JPGameDict.lua", "r") then
        return testGame
    end
    local directories = {
        "runtime/",
        "dictionaries/",
        "",
    }
    for _, dir in ipairs(directories) do
        local path = dir .. name .. ".lua"
        local file = io.open(path, "r")
        if file then
            file:close()
            return dofile(path)
        end
    end
    error("モジュールが見つかりません: " .. name)
end

local drawn, missing = 0, 0

--[[
    テスト用の画像ハンドルを返す。
]]--
function NewImageHandle()
    return {
        Load = function() end,
    }
end

--[[
    画像描画回数を記録する。
]]--
function DrawImage()
    drawn = drawn + 1
end

--[[
    代替文字が描画された回数を記録する。
]]--
function DrawString(left, top, align, height, font, text)
    if text and text:find("%[U%+") then
        missing = missing + 1
    end
end

--[[
    テスト用の文字列幅を返す。
]]--
function DrawStringWidth(height, font, text)
    return #text * height * 0.5
end

--[[
    テスト用のカーソル位置を返す。
]]--
function DrawStringCursorIndex()
    return 1
end

--[[
    描画色の変更を受け取るテスト用関数。
]]--
function SetDrawColor()
end

--[[
    テスト用の画面サイズを返す。
]]--
function GetScreenSize()
    return 1920, 1080
end

--[[
    PoBのコンソール出力を標準出力へ転送する。
]]--
function ConPrintf(...)
    print("[con] " .. string.format(...))
end

local clipboard = ""
os.remove("PoBJPDictionary.state")

--[[
    テスト用クリップボードの内容を返す。
]]--
function Paste()
    return clipboard
end

package.loaded["lua-utf8"] = {
    len = function(text)
        return #text
    end,
}
dofile("runtime/JPHook.lua")
local fails = 0

--[[
    実際の値と期待値を比較し、不一致を記録する。
]]--
local function eq(actual, expected, label)
    if actual ~= expected then
        fails = fails + 1
        print("失敗", label, "\n 実際:", actual, "\n 期待:", expected)
    end
end

-- グリフが全サイズで実際に引けるか (今回のバグの再発防止)
print("\n=== グリフ解決 (全PoB描画高) ===")
for _, h in ipairs({12, 14, 16, 18, 20, 22, 24}) do
    drawn, missing = 0, 0
    DrawString(0, 0, "LEFT", h, "VAR", "ツリー計算珊瑚の指輪")
    local ok = (drawn >= 10 and missing == 0)
    if not ok then
        fails = fails + 1
    end
    print(string.format("  height %2d: DrawImage %2d回 / [U+]表示 %d → %s",
        h, drawn, missing, ok and "OK" or "NG"))
end

print("\n=== 翻訳回帰 ===")
eq(_G.JpTranslate("Storm Brand"), "ストームブランド", "skill")
eq(_G.JpTranslate("Coral Ring"), "珊瑚の指輪", "item")
eq(_G.JpTranslate("+60 to maximum Life"), "最大ライフ +60", "mod")
eq(_G.JpTranslate("Every 4 seconds, Regenerate 100% of Life over one second"), "4秒ごとにライフの100%を1秒かけて自動回復する", "ToN")
eq(_G.JpTranslate("Ghoul Bite"), "グールの咬傷", "rare")
eq(_G.JpTranslate("Skill Hit Damage"), "スキルヒットダメージ", "calc")
eq(_G.JpTranslate("(Recently refers to the past 4 seconds)"), "(「最近」は過去4秒間を指す)", "reminder")
eq(_G.JpTranslate("Put your faith in intellect rather than mysticism."), "神秘ではなく、知性にこそ信を置け。", "flavour")
eq(_G.JpTranslate("+10% to Critical Strike Multiplier per Nearby Enemy, up to +100%"), "近くの敵1体ごとにクリティカルダメージ倍率 +10%、最大 +100%", "node stat")
eq(_G.JpTranslate("Body Armour"), "鎧", "slot")
eq(_G.JpTranslate("Major God"), "上級神", "pantheon major god terminology")
eq(_G.JpTranslate("Minor God"), "下級神", "pantheon minor god terminology")
eq(_G.JpTranslate("Unbuffed"), "バフなし", "calculation mode unbuffed")
eq(_G.JpTranslate("Buffed"), "バフ適用", "calculation mode buffed")
eq(_G.JpTranslate("In Combat"), "戦闘中", "calculation mode combat")
eq(_G.JpTranslate("This controls the calculation of the stats shown in this tab."), "このタブに表示されるステータスの計算方法を設定します。", "calculation mode help heading")
eq(_G.JpTranslate("The stats in the sidebar are always shown in Effective DPS mode, regardless of this setting."), "サイドバーのステータスは、この設定にかかわらず常に実効DPSモードで表示されます。", "calculation mode sidebar help")
eq(_G.JpTranslate("Unbuffed: No auras, buffs, or other support skills or effects will apply. This is equivalent to standing in town."), "バフなし: オーラ、バフ、その他の支援スキルや効果は適用されません。街にいる状態と同等です。", "calculation mode unbuffed help")
eq(_G.JpTranslate("Buffed: Aura and buff skills apply. This is equivalent to standing in your hideout with auras and buffs turned on."), "バフ適用: オーラとバフスキルが適用されます。オーラとバフを有効にして隠れ家にいる状態と同等です。", "calculation mode buffed help")
eq(_G.JpTranslate("In Combat: Charges and combat buffs such as Onslaught will also apply. This will show your character sheet stats in combat."), "戦闘中: チャージとオンスロートなどの戦闘バフも適用されます。戦闘中のキャラクターシートのステータスが表示されます。", "calculation mode combat help")
eq(_G.JpTranslate("Effective DPS: Curses and enemy properties (such as resistances and status conditions) will also apply. This estimates your true DPS."), "実効DPS: 呪いと敵の特性 (耐性や状態など) も適用されます。実際のDPSを推定します。", "calculation mode effective help")
eq(_G.JpTranslate("Influence"), "インフルエンス", "influence terminology manual precedence")
eq(_G.JpTranslate("Crafting Bench"), "クラフトベンチ", "mod source crafting bench")
eq(_G.JpTranslate("Essence"), "エッセンス", "mod source essence")
eq(_G.JpTranslate("Beastcraft"), "ビーストクラフト", "mod source beastcraft")
eq(_G.JpTranslate("[(40-60)% increased Duration of Ailments of types you haven't inflicted Recently] (Suffix)"), "[直近付与していない種類の状態異常の持続時間が(40-60)%増加する] (サフィックス)", "essence mod bracket and suffix")
eq(_G.JpTranslate("Prefix"), "プレフィックス", "prefix terminology")
eq(_G.JpTranslate("Suffix"), "サフィックス", "suffix terminology")
eq(_G.JpTranslate("Crusader"), "クルセイダー", "crusader influence manual precedence")
local dropdownTranslations = {
        ["Elder"] = "エルダー",
        ["Hunter"] = "ハンター",
        ["Redeemer"] = "リディーマー",
        ["Catalyst"] = "カタリスト",
        ["Abrasive (Attack)"] = "研磨のカタリスト (アタック)",
        ["Accelerating (Speed)"] = "加速のカタリスト (スピード)",
        ["Dextral (Suffix)"] = "右側のカタリスト (サフィックス)",
        ["Fertile (Life & Mana)"] = "生命力のカタリスト (ライフ・マナ)",
        ["Imbued (Caster)"] = "教示のカタリスト (キャスター)",
        ["Intrinsic (Attribute)"] = "本質のカタリスト (能力値)",
        ["Noxious (Physical & Chaos Damage)"] = "有毒なカタリスト (物理・混沌ダメージ)",
        ["Prismatic (Resistance)"] = "プリズムのカタリスト (耐性)",
        ["Sinistral (Prefix)"] = "左側のカタリスト (プレフィックス)",
        ["Tempering (Defence)"] = "焼き直しのカタリスト (防御)",
        ["Turbulent (Elemental)"] = "大荒れのカタリスト (元素)",
        ["Unstable (Critical)"] = "不安定なカタリスト (クリティカル)",
}
for source, expected in pairs(dropdownTranslations) do
        eq(_G.JpTranslate(source), expected, "item dropdown: " .. source)
end
eq(_G.JpTranslate("An arcane pattern, secrets bound. Blind truth splinters with lies abound."), "神秘の模様に縛られし秘密。嘘の前に砕ける光りなき真実。", "official passive node flavour precedence")
eq(_G.JpTranslate("You can use Ctrl +/- (or Ctrl+Scroll) to zoom in and out and Ctrl+0 to reset."), "Ctrl +/- (またはCtrl+スクロール) で拡大・縮小し、Ctrl+0でリセットできます。", "notes zoom help")
eq(_G.JpTranslate("This field also supports different colors.  Using the caret symbol (^) followed by a Hex code or a number (0-9) will set the color."), "この欄では色も指定できます。キャレット記号 (^) の後に16進カラーコードまたは数字 (0～9) を入力すると、文字色が変わります。", "notes colour help")
eq(_G.JpTranslate("Below are some common color codes PoB uses:"), "PoBでよく使われるカラーコード:", "notes common colours")
eq(_G.JpTranslate("FIRE"), "火", "notes fire colour")
eq(_G.JpTranslate("COLD"), "冷気", "notes cold colour manual precedence")
eq(_G.JpTranslate("LIGHTNING"), "雷", "notes lightning colour")
eq(_G.JpTranslate("CHAOS"), "混沌", "notes chaos colour")
eq(_G.JpTranslate("DEXTERITY"), "敏捷", "notes dexterity colour manual precedence")
eq(_G.JpTranslate("UNIQUE"), "ユニーク", "notes unique colour")
eq(_G.JpTranslate("DEFAULT"), "デフォルト", "notes default colour")
eq(_G.JpTranslate("Body Armour: Energy Shield"), "鎧: エナジーシールド", "item type filter body armour es")
eq(_G.JpTranslate("Body Armour: Armour/Evasion/Energy Shield"), "鎧: アーマー/回避/エナジーシールド", "item type filter triple defence")
eq(_G.JpTranslate("Boots: Armour/Energy Shield"), "靴: アーマー/エナジーシールド", "item type filter boots")
eq(_G.JpTranslate("Dagger: Rune Dagger"), "短剣: ルーンダガー", "item type filter rune dagger")
eq(_G.JpTranslate("Flask: Hybrid"), "フラスコ: ハイブリッド", "item type filter flask")
eq(_G.JpTranslate("Jewel: Timeless"), "ジュエル: タイムレス", "item type filter jewel")
eq(_G.JpTranslate("One Handed Sword: Thrusting"), "片手剣: 刺突剣", "item type filter thrusting sword")
eq(_G.JpTranslate("Shield: Evasion/Energy Shield"), "盾: 回避/エナジーシールド", "item type filter shield")
eq(_G.JpTranslate("Staff: Warstaff"), "スタッフ: ウォースタッフ", "item type filter warstaff")
eq(_G.JpTranslate("Normal"), "ノーマル", "rarity filter normal")
eq(_G.JpTranslate("Magic"), "マジック", "rarity filter magic")
eq(_G.JpTranslate("Rare"), "レア", "rarity filter rare")
eq(_G.JpTranslate("Unique"), "ユニーク", "rarity filter unique")
eq(_G.JpTranslate("Relic"), "レリック", "rarity filter relic")
eq(_G.JpTranslate("+60 to maximum Life/+112 to maximum Energy Shield"), "最大ライフ +60/最大エナジーシールド +112", "slash joined mod filter")
eq(_G.JpTranslate("Chaos"), "混沌", "damage type terminology")
eq(_G.JpTranslate("Chaos Damage"), "混沌ダメージ", "chaos damage terminology")
eq(_G.JpTranslate("Rage"), "憤怒", "rage terminology")
eq(_G.JpTranslate("Rage Cost"), "憤怒コスト", "rage cost terminology")
eq(_G.JpTranslate("Exposure Type"), "暴露の種類", "exposure terminology")
eq(_G.JpTranslate("Consecrated Ground"), "神聖領域", "consecrated ground terminology")
eq(_G.JpTranslate("Are you on Consecrated Ground?"), "神聖領域の上にいるか?", "consecrated ground question")
eq(_G.JpTranslate("Rage Vortex"), "レイジヴォーテックス", "official skill name precedence")
eq(_G.JpTranslate("Enemy Phys D R                                Physical Damage reductionArmoured"), "敵の物理ダメージ軽減", "map mod dropdown label")
eq(_G.JpTranslate("reduced Flask Charges                                Gainsof Drought"), "フラスコチャージ獲得量減少", "map mod suffix label")
eq(_G.JpTranslate("Value"), "値", "breakdown value header")
eq(_G.JpTranslate("Stat"), "ステータス", "breakdown stat header")
eq(_G.JpTranslate("Source"), "入手元", "breakdown source header")
eq(_G.JpTranslate("Skill set:"), "スキルセット:", "skill set label")
eq(_G.JpTranslate("Config set:"), "コンフィグセット:", "config set label")
eq(_G.JpTranslate("Show All Configurations"), "すべてのコンフィグを表示", "config all toggle")
eq(_G.JpTranslate("Are you Chilled?"), "冷却状態か?", "chill config")
eq(_G.JpTranslate("Are your Minions always on Full Life?"), "ミニオンは常にライフが全快か?", "minion full life config")
eq(_G.JpTranslate("Minion is always on Full Energy Shield?"), "ミニオンは常にエナジーシールドが全快か?", "minion full es config")
eq(_G.JpTranslate("Current build:"), "現在のビルド:", "current build label")
eq(_G.JpTranslate("6 Warnings"), "警告: 6 件", "warning count")
eq(_G.JpTranslate("Current build:  GOD"), "現在のビルド: GOD", "current build value")
eq(_G.JpTranslate("This is for Blood Sap Tincture, but will limit you to only applying a single Bleed on the enemy"), "血の樹液のチンキ用。ただし敵への出血付与が1つに制限される", "blood sap tincture tooltip")
eq(_G.JpTranslate("This is for low tolerance, but will limit you to only applying poison a single time"), "低耐性用。ただし毒付与が1回に制限される", "low tolerance tooltip")
eq(_G.JpTranslate("'Hall of Grandmasters'"), "「グランドマスターの殿堂」", "hall of grandmasters tooltip")
eq(_G.JpTranslate("Profane Ground"), "冒涜領域", "profane ground terminology")
eq(_G.JpTranslate("Are you on ^xB97123Burning ^7Ground?"), "燃焼領域の上にいるか?", "burning ground question")
eq(_G.JpTranslate("Are you on ^x3F6DB3Chilled ^7Ground?"), "冷却領域の上にいるか?", "chilled ground question")
eq(_G.JpTranslate("Are you on ^xADAA47Shocked ^7Ground?"), "感電領域の上にいるか?", "shocked ground question")
eq(_G.JpTranslate("Guardian / Pinnacle Boss adds the following modifiers:"), "ガーディアン/ピナクルボスには次のModが追加されます:", "boss tooltip heading")
eq(_G.JpTranslate("Is the enemy Maimed?"), "敵は重傷状態か?", "maim terminology")
eq(_G.JpTranslate("Is the enemy Hindered?"), "敵は妨害状態か?", "hinder terminology")
eq(_G.JpTranslate("Is the enemy Excommunicated?"), "敵は破門状態か?", "excommunicate terminology")
eq(_G.JpTranslate("Is the enemy Debilitated?"), "敵は弱体化状態か?", "debilitate terminology")
eq(_G.JpTranslate("Is the enemy Crushed?"), "敵は破砕状態か?", "crushed terminology")
eq(_G.JpTranslate("Is the enemy Unnerved?"), "敵は狼狽状態か?", "unnerved terminology")
eq(_G.JpTranslate("Are you on Fungal Ground?"), "真菌領域の上にいるか?", "fungal ground terminology")
eq(_G.JpTranslate("Is the enemy ^xB97123Ignited?"), "敵は ^xB97123発火状態か?", "coloured enemy status label")
eq(_G.JpTranslate("Is the enemy ^xB97123Burning ^7Ground?"), "敵は ^xB97123燃焼 ^7領域の上にいるか?", "coloured enemy ground label")
eq(_G.JpTranslate("# of Mania Stacks"), "躁病スタック数", "mania terminology")
eq(_G.JpTranslate("# of Gale Force"), "強風数", "gale force terminology")
eq(_G.JpTranslate("Do you have Chaotic Might?"), "混沌の力状態か?", "chaotic might terminology")
eq(_G.JpTranslate("Do you have Sacrificial Zeal?"), "犠牲的熱意状態か?", "sacrificial zeal terminology")
eq(_G.JpTranslate("Are you Fortified?"), "堅牢化状態か?", "fortify terminology")
eq(_G.JpTranslate("Do you have Phasing?"), "透明化状態か?", "phasing terminology")
eq(_G.JpTranslate("Fortification"), "堅牢化", "fortification terminology")
eq(_G.JpTranslate("Do you have Tailwind?"), "追い風状態か?", "tailwind terminology")
eq(_G.JpTranslate("Do you have Alchemist's Genius?"), "錬金術師の天才状態か?", "alchemists genius terminology")
eq(_G.JpTranslate("Are you Elusive?"), "身躱し状態か?", "elusive terminology")
eq(_G.JpTranslate("Do you have Divinity?"), "神性状態か?", "divinity terminology")
eq(_G.JpTranslate("Do you have Wild Savagery?"), "野生の獰猛さ状態か?", "wild savagery terminology")
eq(_G.JpTranslate("Is Pendulum of Destruction active?"), "破壊の中心が有効か?", "pendulum terminology")
eq(_G.JpTranslate("Is Bastion of Hope active?"), "希望の要塞が有効か?", "bastion terminology")
eq(_G.JpTranslate("Is Magmatic Strikes active?"), "マグマストライクが有効か?", "magmatic strike terminology")
eq(_G.JpTranslate("# of Fragile Regrowth Stacks"), "儚い再生のスタック数", "fragile regrowth terminology")
eq(_G.JpTranslate("# of Impales on enemy (if not maximum)"), "敵の串刺し数 (最大でない場合)", "impale count terminology")
eq(_G.JpTranslate("Is Champion's Intimidate active?"), "チャンピオンの威嚇が有効か?", "intimidate terminology")
eq(_G.JpTranslate("Augyre rotating buff"), "アージャイア の交代バフ", "augyre terminology")
eq(_G.JpTranslate("Do you have Avatar Of Fire?"), "アバターオブファイアーを持つか?", "avatar of fire terminology")
eq(_G.JpTranslate("Do you have Manastorm's Buff?"), "マナストーム のバフを持つか?", "manastorm terminology")
eq(_G.JpTranslate("Gamblesprint Movement Speed"), "ギャンブルスプリント の移動速度", "gamblesprint terminology")
eq(_G.JpTranslate("Do you have Fanaticism?"), "熱狂状態か?", "fanaticism terminology")
eq(_G.JpTranslate("Have Acceleration Shrine?"), "加速のシュライン有効?", "acceleration shrine terminology")
eq(_G.JpTranslate("Have Brutal Shrine?"), "残忍なシュライン有効?", "brutal shrine terminology")
eq(_G.JpTranslate("Have Divine Shrine?"), "神のシュライン有効?", "divine shrine terminology")
eq(_G.JpTranslate("Have Echoing Shrine?"), "反響するシュライン有効?", "echoing shrine terminology")
eq(_G.JpTranslate("Have Gloom Shrine?"), "暗闇のシュライン有効?", "gloom shrine terminology")
eq(_G.JpTranslate("Have Greater Freezing Shrine?"), "グレーター凍結のシュライン有効?", "greater freezing shrine terminology")
eq(_G.JpTranslate("Have Greater Shocking Shrine?"), "グレーター感電のシュライン有効?", "greater shocking shrine terminology")
eq(_G.JpTranslate("Have Greater Skeletal Shrine?"), "グレーター骨のシュライン有効?", "greater skeletal shrine terminology")
eq(_G.JpTranslate("Have Impenetrable Shrine?"), "鉄壁のシュライン有効?", "impenetrable shrine terminology")
eq(_G.JpTranslate("Have Massive Shrine?"), "巨大化のシュライン有効?", "massive shrine terminology")
eq(_G.JpTranslate("Have Replenishing Shrine?"), "補充のシュライン有効?", "replenishing shrine terminology")
eq(_G.JpTranslate("Have Resistance Shrine?"), "耐性のシュライン有効?", "resistance shrine terminology")
eq(_G.JpTranslate("Have Resonating Shrine?"), "チャージのシュライン有効?", "resonating shrine terminology")
eq(_G.JpTranslate("Have Lesser Acceleration Shrine?"), "加速のレッサーシュライン有効?", "lesser acceleration shrine terminology")
eq(_G.JpTranslate("Have Lesser Brutal Shrine?"), "残忍なレッサーシュライン有効?", "lesser brutal shrine terminology")
eq(_G.JpTranslate("Have Lesser Impenetrable Shrine?"), "鉄壁のレッサーシュライン有効?", "lesser impenetrable shrine terminology")
eq(_G.JpTranslate("Have Lesser Massive Shrine?"), "巨大化のレッサーシュライン有効?", "lesser massive shrine terminology")
eq(_G.JpTranslate("Have Lesser Replenishing Shrine?"), "補充のレッサーシュライン有効?", "lesser replenishing shrine terminology")
eq(_G.JpTranslate("Have Lesser Resistance Shrine?"), "耐性のレッサーシュライン有効?", "lesser resistance shrine terminology")
eq(_G.JpTranslate("Tincture"), "チンキ", "tincture terminology")
eq(_G.JpTranslate("Save As"), "別名保存", "save as terminology")
eq(_G.JpTranslate("Save Changes"), "変更を保存", "save changes dialog title")
eq(_G.JpTranslate("This build has unsaved changes."), "このビルドには未保存の変更があります。", "unsaved changes dialog body")
eq(_G.JpTranslate("Do you want to save them before exiting?"), "終了する前に保存しますか?", "unsaved changes dialog question")
eq(_G.JpTranslate("Do you want to save them now?"), "今すぐ保存しますか?", "save changes dialog question")
eq(_G.JpTranslate("Enter folder name:"), "フォルダ名を入力:", "new folder name prompt")
eq(_G.JpTranslate("Quiver"), "矢筒", "quiver terminology")
eq(_G.JpTranslate("shield"), "盾", "shield terminology")
eq(_G.JpTranslate("Claw"), "鉤爪", "claw terminology")
eq(_G.JpTranslate("Crit Chance"), "クリ率", "critical chance terminology")
eq(_G.JpTranslate("Crit Multiplier"), "クリ倍率", "critical multiplier terminology")
eq(_G.JpTranslate("Crit Effect Mod"), "クリ効果補正", "critical effect terminology")
eq(_G.JpTranslate("# of Corrosion Stacks"), "腐食スタック数", "corrosion terminology")
eq(_G.JpTranslate("^x7F7F7FThis is a list of items that will be shared between all of\nyour builds.\nYou can add items to this list by dragging them from\none of the other lists."), "^x7F7F7Fこのリストのアイテムはすべてのビルドで共有されます。\n他のリストからアイテムをドラッグすると、このリストに追加できます。", "coloured multiline item help")
assert(_G.JpTranslate("^7Double-click an item from one of the lists,\nor copy and paste an item from in game\n(hover over the item and Ctrl+C) to view or edit\nthe item and add it to your build. You can \nalso clone an item within Path of Building by \ncopying and pasting it with Ctrl+C and Ctrl+V.\n\nYou can Control + Click an item to equip it, or \ndrag it onto the slot.  This will also add it to \nyour build if it's from the unique/template list.\nIf there's 2 slots an item can go in, \nholding Shift will put it in the second."):find("リスト内のアイテムをダブルクリック", 1, true), "coloured item instructions")
eq(_G.JpTranslate("If you have a guaranteed source of ^xADAA47Shock^7,\nthe strongest one will apply instead unless this option would apply a stronger ^xADAA47Shock."), "確定で感電を付与する効果がある場合、こちらの設定によってより強い感電が適用されない限り、最も強い感電が適用されます。", "shock config tooltip")
eq(_G.JpTranslate("Covered in Ash applies the following to the enemy:\n\t20% increased ^xB97123Fire ^7Damage taken\n\t20% less Movement Speed"), "灰まみれは敵に以下を与える:\n\t火ダメージを受ける量が20%増加\n\t移動スピードが20%低下", "ash config tooltip")
assert(_G.JpTranslate("\n^7Used to fill in defaults for specific boss skills if the boss config is not set\n\nBosses' damage is modified by roll range configuration, defaulted at a 70% roll, at the normal monster level for your character level (capped at 85)\nFill in the exact damage numbers if more precision is needed"):find("ボス設定が未指定の場合", 1, true), "boss skill config tooltip")
assert(_G.JpTranslate("You can be considered to be on Full ^xE05030Life ^7if you have at least 100% ^xE05030Life ^7left.\nYou will automatically be considered to be on Full ^xE05030Life ^7if you have Chaos Inoculation,\nbut you can use this option to force it if necessary."):find("ライフが100%以上", 1, true), "full life config tooltip")
assert(_G.JpTranslate("You will automatically be considered to be on Low ^x7070FFMana ^7if you have at least 50% ^x7070FFmana ^7reserved,\nbut you can use this option to force it if necessary."):find("低マナ状態", 1, true), "low mana config tooltip")
assert(_G.JpTranslate("You will automatically be considered to have unbroken ^xFFFF77Ward ^7if you have ^xAF6025Olroth's Resolve ^7active or\nan Iron Flask with enough Flask Charges gained on ^xFFFF77Ward ^7Break."):find("オルロスの決意", 1, true), "unbroken ward config tooltip")
assert(_G.JpTranslate("Controls how modifiers which choose a random element will function.\n\tAverage: Modifiers will grant one third of their value to ^xB97123Fire^7, ^x3F6DB3Cold^7, and ^xADAA47Lightning ^7simultaneously\n\t^xB97123Fire ^7/ ^x3F6DB3Cold ^7/ ^xADAA47Lightning^7: Modifiers will grant their full value as the specified element\nIf a modifier chooses between just two elements, the full value can only be given as those two elements."):find("ランダムな元素", 1, true), "random element config tooltip")
eq(_G.JpTranslate("You can be considered to be on Full ^xE05030Life ^7if you have at least 100% ^xE05030Life ^7left."), "ライフが100%以上残っていれば、ライフ全快状態とみなせます。", "single line full life tooltip")
eq(_G.JpTranslate("^xB97123Fire ^7/ ^x3F6DB3Cold ^7/ ^xADAA47Lightning^7: Modifiers will grant their full value as the specified element"), "^xB97123火 / 冷気 / 雷: 指定した元素に値の全量を与えます。", "single line random element tooltip")
eq(_G.JpTranslate("Socket Groups:"), "ソケットグループ:", "socket groups label")
eq(_G.JpTranslate("View Skill Details:"), "スキル詳細を表示:", "skill details label")
eq(_G.JpTranslate("Flask 3:"), "フラスコ3:", "flask slot label")
eq(_G.JpTranslate("Effective \"Health\" Pool:"), "実効ヘルスプール:", "health pool label")
eq(_G.JpTranslate("Monsters deal (50 to 69)% extra Physical Damage as Fire"), "モンスターは物理ダメージの50～69%を追加火ダメージとして与える", "map mod tooltip")
eq(_G.JpTranslate("Players have 20% less Armour"), "全てのプレイヤーのアーマーが20%低下する", "map mod player penalty")
eq(_G.JpTranslate("Character import status: Idle"), "キャラクターインポート状態: 待機中", "character import status")
eq(_G.JpTranslate("Character import status: Character list successfully retrieved."), "キャラクターインポート状態: キャラクター一覧を取得しました。", "character list status")
eq(_G.JpTranslate("Choose character to import data from:"), "データをインポートするキャラクターを選択:", "character selector prompt")
eq(_G.JpTranslate("League:"), "リーグ:", "league label")
eq(_G.JpTranslate("Passive Tree and Jewels"), "パッシブツリーとジュエル", "character import tree button")
eq(_G.JpTranslate("Items and Skills"), "アイテムとスキル", "character import items button")
eq(_G.JpTranslate("Share"), "共有", "build share button")
eq(_G.JpTranslate("Equipped items:"), "装備中のアイテム:", "equipped items label")
eq(_G.JpTranslate("Weapon Set:"), "武器セット:", "weapon set label")
eq(_G.JpTranslate("Enter a build code/URL below:"), "以下にビルドコード/URLを入力:", "party import prompt")
eq(_G.JpTranslate("Show Advanced Info"), "詳細情報を表示", "party advanced info")
eq(_G.JpTranslate("<No skills added yet>"), "<スキル未追加>", "empty skill selector")
eq(_G.JpTranslate("Any slot"), "全スロット", "item slot filter")
eq(_G.JpTranslate("Sort by Full DPS"), "フルDPS順", "item sort full dps")
eq(_G.JpTranslate("Sort by Attack/Cast Speed"), "攻撃/詠唱速度順", "item sort speed")
eq(_G.JpTranslate("Sort by Energy Shield"), "エナジーシールド順", "item sort energy shield")
eq(_G.JpTranslate("Sort by Recoverable ES"), "回復可能ES順", "item sort recoverable es")
eq(_G.JpTranslate("Sort by Mana"), "マナ順", "item sort mana")
eq(_G.JpTranslate("Sort by Spell Suppression Chance"), "スペル抑制率順", "item sort suppression")
eq(_G.JpTranslate("Include in Full DPS:"), "フルDPSに含める:", "full dps wording")
eq(_G.JpTranslate("Double-click an item from one of the lists,"), "リスト内のアイテムをダブルクリックするか、", "item help line")
eq(_G.JpTranslate("Usage Tips:"), "使用方法:", "skill usage tips")
eq(_G.JpTranslate("Default gem level:"), "既定のジェムレベル:", "default gem level")
eq(_G.JpTranslate("Normal Maximum"), "通常最大", "gem level option")
eq(_G.JpTranslate("Sorting... (42%)"), "並べ替え中... (42%)", "sorting progress")
eq(_G.JpTranslate("To import a build, enter URL or code here:"), "ビルドをインポートするには、ここにURLまたはコードを入力:", "build import prompt")
eq(_G.JpTranslate("Attack Dodge Chance"), "アタック回避率", "attack dodge terminology")
eq(_G.JpTranslate("Spell Dodge Chance"), "スペル回避率", "spell dodge terminology")
eq(_G.JpTranslate("Avoidance Chance"), "回避率", "avoidance terminology")
eq(_G.JpTranslate("Balance of Terror"), "恐怖の均衡", "unique name terminology")
eq(_G.JpTranslate("Chemist's"), "化学者の", "flask prefix from RePoE")
eq(_G.JpTranslate("of Staunching"), "止血の", "flask suffix from RePoE")
eq(_G.JpTranslate("Chemist's Quicksilver Flask of Staunching"), "化学者の 水銀のフラスコ 止血の", "composed flask name")
eq(_G.JpTranslate("No update available."), "利用可能なアップデートはありません。", "update status")
eq(_G.JpTranslate("You do not meet the Strength requirement of Shield Charge"), "必要筋力を満たしていません: シールドチャージ", "requirement warning")
eq(_G.JpTranslate("Effective flask stats:"), "フラスコの実効ステータス:", "flask tooltip")
eq(_G.JpTranslate("Deactivating this flask will give you:"), "このフラスコを解除すると以下を得ます:", "flask deactivate tooltip")
eq(_G.JpTranslate("You are missing Mana reservation"), "マナリザーブが不足しています", "mana reservation warning")
eq(_G.JpTranslate("Your unreserved Mana is negative"), "未予約マナがマイナスです", "negative mana warning")
eq(_G.JpTranslate("You have too many gems in your Gloves slot"), "この装備にはジェムが多すぎます: 手袋スロット", "gem count warning")
local warningTranslations = {
        ["You have too many passive points allocated"] = "パッシブポイントを割り振りすぎています",
        ["You have too many ascendancy points allocated"] = "アセンダンシーポイントを割り振りすぎています",
        ["You have too many secondary ascendancy points allocated"] = "セカンダリアセンダンシーポイントを割り振りすぎています",
        ["Bleed DPS exceeds in game limit"] = "出血DPSがゲーム内上限を超えています",
        ["Corrupting Blood DPS exceeds in game limit"] = "汚染血液DPSがゲーム内上限を超えています",
        ["Ignite DPS exceeds in game limit"] = "発火DPSがゲーム内上限を超えています",
        ["Burning Ground DPS exceeds in game limit"] = "燃焼領域DPSがゲーム内上限を超えています",
        ["Mirage Burning Ground DPS exceeds in game limit"] = "ミラージ燃焼領域DPSがゲーム内上限を超えています",
        ["Poison DPS exceeds in game limit"] = "毒DPSがゲーム内上限を超えています",
        ["Caustic Ground DPS exceeds in game limit"] = "腐食地面DPSがゲーム内上限を超えています",
        ["Mirage Caustic Ground DPS exceeds in game limit"] = "ミラージ腐食地面DPSがゲーム内上限を超えています",
        ["DoT DPS exceeds in game limit"] = "DoT DPSがゲーム内上限を超えています",
        ["Full Dot DPS exceeds in game limit"] = "フルDoT DPSがゲーム内上限を超えています",
        ["Minion Bleed DPS exceeds in game limit"] = "ミニオンの出血DPSがゲーム内上限を超えています",
        ["Minion Ignite DPS exceeds in game limit"] = "ミニオンの発火DPSがゲーム内上限を超えています",
        ["Minion Poison dps exceeds in game limit"] = "ミニオンの毒DPSがゲーム内上限を超えています",
        ["Minion DoT DPS exceeds in game limit"] = "ミニオンのDoT DPSがゲーム内上限を超えています",
        ["You do not have enough Accuracy for Precise Technique"] = "プレサイステクニックに必要な命中率が不足しています",
        ["Your unreserved Life is below 1"] = "未予約ライフが1未満です",
        ["You have more than one Aspect skill active"] = "複数のアスペクトスキルが有効になっています",
}
for source, expected in pairs(warningTranslations) do
        eq(_G.JpTranslate(source), expected, "upstream warning: " .. source)
end
eq(_G.JpTranslate("You do not have enough Life to use: Storm Brand"), "使用に必要なライフが不足しています: ストームブランド", "dynamic life cost warning")
eq(_G.JpTranslate("You do not have enough Energy Shield and Mana to use: Storm Brand"), "使用に必要なエナジーシールドとマナが不足しています: ストームブランド", "dynamic ES and mana cost warning")
eq(_G.JpTranslate("You do not have enough Unreserved Mana% to use: Storm Brand"), "使用に必要な未予約マナ%が不足しています: ストームブランド", "dynamic percent cost warning")
eq(_G.JpTranslate("You are exceeding jewel limit with the jewel Coral Ring"), "ジュエルの装備上限を超えています: 珊瑚の指輪", "dynamic jewel limit warning")
eq(_G.JpTranslate("You have eligible items missing an anoint: Amulet, Helmet"), "アノイント可能なアイテムにアノイントがありません: アミュレット, 兜", "dynamic missing anoint warning")
clipboard = "レアリティ: レア\nX\n珊瑚の指輪\n--------\n最大ライフ +60"
assert(Paste():find("Coral Ring", 1, true) and Paste():find("+60 to maximum Life", 1, true), "import逆変換")
print("  インポート逆変換: OK")

-- 日本語アイテムの貼り付け: ヘッダ/フラグ行が英語化されずに残ると、PoB が
-- それを Mod 行と誤認して「(PoBでは未対応)」の赤字になる。全行を検査する。
clipboard = table.concat({
    "アイテムクラス: ボディアーマー", "レアリティ: レア", "地獄の殻", "黄昏のレガリア",
    "--------", "品質: +30% (増強)", "エナジーシールド: 1152 (増強)",
    "--------", "装備要求:", "レベル: 84", "知性: 293",
    "--------", "ソケット: W-W-W-W-W-W", "--------", "アイテムレベル: 89",
    "--------", "明示防御力モッドの強さが12%増加する (enchant)",
    "--------", "ソケットされた効果範囲ジェムのレベル +2 (implicit)",
    "--------", "知性 +55", "最大エナジーシールド +112",
    "--------", "コラプト", "スプリット",
}, "\n")
local conv = Paste()
local leftovers = {}
for line in (conv .. "\n"):gmatch("([^\n]*)\n") do
    -- アイテム名(レア生成名)と Item Class の値は日本語のままでも実害なし
    -- (PoB は Item Class 行を読み飛ばし、名前はそのまま表示するだけ)
    if line:find("[\128-\255]") and line ~= "地獄の殻" and not line:find("^Item Class:") then
        leftovers[#leftovers + 1] = line
    end
end
if #leftovers > 0 then
    fails = fails + 1
    print("FAIL 日本語アイテム貼り付け: Mod誤判定される行が残存")
    for _, line in ipairs(leftovers) do
        print("      " .. line)
    end
end
assert(conv:find("Requirements:", 1, true), "装備要求→Requirements")
assert(conv:find("\nSplit", 1, true), "スプリット→Split")
assert(conv:find("12%% increased Explicit Defence Modifier magnitudes %(enchant%)"), "enchantタグ付きMod")
print("  日本語アイテム貼り付け (ヘッダ/フラグ/タグ付きMod): OK")

-- 全角コロンの日本語クライアント形式でもPasteフックが起動すること
clipboard = "アイテムクラス： ボディアーマー\nレアリティ： レア\n珊瑚の指輪\n--------\n最大ライフ +60"
local convWide = Paste()
assert(convWide:find("Rarity: RARE", 1, true), "全角コロンのレアリティ変換")
assert(convWide:find("+60 to maximum Life", 1, true), "全角コロンのMod変換")
print("  全角コロンの日本語アイテム貼り付け: OK")

-- Ctrl+Jメニューに独立した日本語アイテム取込チェックボックスがあること。
local openedMenu
local pressedKeys = { CTRL = true, j = true }
_G.IsKeyDown = function(key)
    return pressedKeys[key] or false
end
_G.new = function(kind, parent, geometry, label, onChange, tooltip, initial)
    return {
        kind = kind,
        geometry = geometry,
        label = label,
        onChange = onChange,
        initial = initial,
    }
end
_G.main = {
    OpenPopup = function(self, width, height, title, controls)
        openedMenu = controls
    end,
}
DrawString(0, 0, "LEFT", 16, "VAR", "open menu")
assert(openedMenu and openedMenu.itemImport, "Ctrl+J menu item import checkbox")
eq(openedMenu.itemImport.label, "日本語アイテムをインポート:",
    "item import checkbox label")
eq(openedMenu.itemImport.initial, true, "item import checkbox initial state")

-- 表示翻訳と日本語アイテム取込は独立して切り替えられること。
_G.JpSetEnabled(false)
eq(_G.JpTranslate("Storm Brand"), "Storm Brand", "display translation disabled")
drawn = 0
DrawString(0, 0, "LEFT", 16, "VAR", "日本語アイテム取込")
assert(drawn > 0, "翻訳無効時も設定メニューの日本語を描画")
clipboard = "レアリティ: レア\nX\n珊瑚の指輪\n--------\n最大ライフ +60"
assert(Paste():find("Coral Ring", 1, true), "英語表示でも日本語アイテムを取込")
_G.JpSetItemImportEnabled(false)
eq(Paste(), clipboard, "item import disabled")
_G.JpSetItemImportEnabled(true)
assert(Paste():find("Coral Ring", 1, true), "item import re-enabled")
_G.JpSetEnabled(true)
print("  英語表示 + 日本語アイテム取込の独立設定: OK")

-- 再読込時も、ゲーム辞書より手動訳を優先する指定を更新する。
local originalDictionary = LoadModule("JPDict")
_G.JpTranslateReload({
        exact = { COLD = "再読込後の冷気" },
        patterns = {},
        preferManual = { COLD = true },
})
eq(_G.JpTranslate("COLD"), "再読込後の冷気", "dictionary reload preferManual")
_G.JpTranslateReload(originalDictionary)

print(fails == 0 and "\nALL_TESTS_PASSED (LuaJIT)" or ("\nFAILURES: " .. fails))
os.remove("PoBJPDictionary.state")
