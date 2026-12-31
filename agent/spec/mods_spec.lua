local support = require("support")
local tablex = require("pl.tablex")
local decode = support.decode

local function search(...)
	local result = support.run({ "mods", ... })
	assert.are.equal(0, result.code, result.stdout .. result.stderr)
	return decode(result.stdout).mods
end

local by_id = support.by_id

-- An executable whose PoB has only its data files, some of them replaced: a
-- replacement gets the text of the real file and returns the new one.
local function with_data(dir, replacements)
	local exe = support.fake_root(dir)
	local data = dir .. "/pob/src/Data"
	assert(support.mkdir(dir .. "/pob/src"))
	support.write(dir .. "/pob/src/HeadlessWrapper.lua", "")
	support.shell("cp", "-rs", support.root .. "/pob/src/Data", data)
	for name, replace in pairs(replacements) do
		local target = data .. "/" .. name .. ".lua"
		local text = support.read(target)
		assert(os.remove(target))
		support.write(target, replace(text))
	end
	return exe
end

-- The expected ids and texts are the trade site's own; the categories are where
-- the mod rolls in the game.
describe("pob-agent mods", function()
	it("prints each matching mod with its trade id, text, kind and categories", function()
		local found = by_id(search("maximum life"))
		assert.are.same({
			tradeId = "explicit.stat_3299347043",
			text = "# to maximum Life",
			kind = "explicit",
			categories = { "Amulet", "Belt", "Boots", "Buckler", "Chest", "CrestShield", "Focus", "Gloves", "Helmet",
				"Ring", "Shield", "Targe", "TowerShield" },
		}, found["explicit.stat_3299347043"])
		assert.are.equal("implicit", found["implicit.stat_3299347043"].kind)
		assert.are.equal("rune", found["rune.stat_3299347043"].kind)
		assert.are.equal("corrupted", found["enchant.stat_3299347043"].kind)
		assert.are.same({ "Belt", "Chest" }, found["enchant.stat_3299347043"].categories)
	end)

	it("restricts the result to one item category", function()
		local all = by_id(search("maximum life"))
		local rings = by_id(search("maximum life", "--category", "Ring"))
		assert.is_not_nil(rings["explicit.stat_3299347043"])
		assert.is_not_nil(all["enchant.stat_3299347043"])
		assert.is_nil(rings["enchant.stat_3299347043"])
		for id, mod in pairs(rings) do
			mod.tiers = nil
			assert.are.same(all[id], mod)
			assert.is_truthy(tablex.find(mod.categories, "Ring"), id)
		end
	end)

	-- The tier of the mod with the text.
	local function tier_of(mod, text)
		assert.is_not_nil(mod, text)
		for _, tier in ipairs(mod.tiers) do
			if tier.text == text then
				return tier
			end
		end
	end

	local function texts_of(tiers)
		return tablex.imap(function(tier)
			return tier.text
		end, tiers)
	end

	it("tells the affix, the origin and the level of each tier on the category, best first", function()
		local spells = by_id(search("increased Critical Hit Chance for Spells", "--category", "Wand"))
		local tiers = spells["explicit.stat_737908626"].tiers
		assert.are.same({
			text = "(60-73)% increased Critical Hit Chance for Spells",
			affix = "suffix",
			origin = "normal",
			level = 76,
		}, tiers[1])
		-- An essence may give the same tier.
		local levels = {}
		for _, tier in ipairs(tiers) do
			if tier.origin == "normal" then
				levels[#levels + 1] = tier.level
			end
		end
		assert.are.same({ 76, 59, 41, 28, 21, 11 }, levels)
	end)

	it("puts a tier with a fixed value above one that only reaches it with the best roll", function()
		local staff = search("maximum number of elemental infusions", "--category", "Staff")
		assert.are.same({
			"+2 to maximum number of Elemental Infusions",
			"+(1-2) to maximum number of Elemental Infusions",
			"+1 to maximum number of Elemental Infusions",
		}, texts_of(staff[1].tiers))
	end)

	it("puts a tier that takes from the stat after those that add to it", function()
		local mace = by_id(search("increased attack speed (local)", "--category", "1HMace"))
		local tiers = mace["explicit.stat_210067635"].tiers
		assert.are.equal("(26-28)% increased Attack Speed", tiers[1].text)
		assert.are.equal("(110-154)% increased Physical Damage\n15% reduced Attack Speed", tiers[#tiers].text)
	end)

	it("puts the largest reduction first when no tier adds to the stat", function()
		local belt = search("reduced flask charges used", "--category", "Belt")
		assert.are.same({
			"(23-25)% reduced Flask Charges used",
			"(20-22)% reduced Flask Charges used",
			"(17-19)% reduced Flask Charges used",
			"(14-16)% reduced Flask Charges used",
			"(11-13)% reduced Flask Charges used",
			"(8-10)% reduced Flask Charges used",
		}, texts_of(belt[1].tiers))
	end)

	-- The desecrated (12-18)%, of another file, keeps its level: the two are compared, as their
	-- average is the same.
	it("leaves out the level that PoB does not tell", function()
		local dir = support.temp_dir(finally)
		local exe = with_data(dir, {
			ModItem = function(text)
				return (text:gsub("level = %d+, ", ""))
			end,
		})
		local args = { "mods", "increased attack speed (local)", "--category", "Bow" }
		local result = support.run(args, { cwd = dir, exe = exe })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local bow = by_id(decode(result.stdout).mods)["explicit.stat_210067635"]
		assert.are.same({ text = "(14-16)% increased Attack Speed", affix = "suffix", origin = "normal" },
			tier_of(bow, "(14-16)% increased Attack Speed"))
		assert.are.equal(65, tier_of(bow,
			"(12-18)% increased Attack Speed\nCompanions have (12-18)% increased Attack Speed").level)
	end)

	it("has no tiers without a category, nor for the kinds that have none", function()
		for _, mod in ipairs(search("maximum life")) do
			assert.is_nil(mod.tiers, mod.tradeId)
		end
		local gloves = by_id(search("increased attack speed", "--category", "Gloves"))
		assert.is_not_nil(gloves["explicit.stat_681332047"].tiers)
		assert.is_nil(gloves["rune.stat_681332047"].tiers)
		assert.is_nil(search("Allocates Burnout", "--category", "Amulet")[1].tiers)
		assert.is_nil(by_id(search("melee strike range", "--category", "Quarterstaff"))["implicit.stat_548198834"].tiers)
	end)

	it("tells every line of a tier, and the kinds of base when only some have it", function()
		local text = "(21-26)% increased Evasion Rating\n+(20-25) to maximum Life"
		local expected = { text = text, affix = "prefix", origin = "normal", level = 33, bases = { "Evasion" } }
		local gloves = by_id(search("maximum life", "--category", "Gloves"))["explicit.stat_3299347043"]
		assert.are.same(expected, tier_of(gloves, text))
		local evasion = by_id(search("increased evasion rating (local)", "--category", "Gloves"))
		assert.are.same(expected, tier_of(evasion["explicit.stat_124859000"], text))
	end)

	-- Only this kind of body armour has the tag of rings, and only some bases of that kind.
	it("tells the names of the bases when their kind does not tell them apart", function()
		local chests = by_id(search("lightning damage to attacks", "--category", "Chest"))
		local tiers = chests["explicit.stat_1754445556"].tiers
		assert.is_true(#tiers > 0)
		for _, tier in ipairs(tiers) do
			assert.are.same({ "Grasping Mail", "Runefather's Grasping Mail", "Runeforged Grasping Mail" }, tier.bases)
		end
	end)

	-- PoB leaves out which passives a mod of a radius jewel changes.
	it("tells the whole line of the mods of radius jewels", function()
		local text = "Notable Passive Skills in Radius also grant (2-3)% increased Area of Effect"
		local jewel = by_id(search("radius also grant increased area of effect", "--category", "RadiusJewel"))
		assert.are.equal("normal", tier_of(jewel["explicit.stat_3391917254"], text).origin)
	end)

	it("tells the affix of each tier of a mod that is a prefix in some and a suffix in others", function()
		local mod = by_id(search("rarity of items found", "--category", "Ring"))["explicit.stat_3917489142"]
		assert.are.equal("prefix", tier_of(mod, "(16-19)% increased Rarity of Items found").affix)
		assert.are.equal("suffix", tier_of(mod, "(15-18)% increased Rarity of Items found").affix)
	end)

	-- PoB has the Golden Shield, a prize of old races, among the bases of tower shields.
	it("does not split the bases by a prize that nobody can roll", function()
		local shield = by_id(search("maximum life", "--category", "TowerShield"))["explicit.stat_3299347043"]
		for _, tier in ipairs(shield.tiers) do
			assert.is_nil(tier.bases, tier.text)
		end
	end)

	it("tells the type of the weapons that have a tier, on a category with several", function()
		local spells = by_id(search("critical hit chance for spells", "--category", "1HWeapon"))
		assert.are.same({ "Wand" }, tier_of(spells["explicit.stat_737908626"],
			"(60-73)% increased Critical Hit Chance for Spells").bases)
	end)

	it("tells the mods of desecrated, bloodmarked and corrupted items by their origin", function()
		local wand = by_id(search("damage as extra physical", "--category", "Wand"))["explicit.stat_4019237939"]
		assert.are.same({
			text = "Gain (21-25)% of Damage as Extra Physical Damage",
			affix = "prefix",
			origin = "desecrated",
			level = 65,
		}, tier_of(wand, "Gain (21-25)% of Damage as Extra Physical Damage"))

		local ring = by_id(search("level of all wind skill", "--category", "Ring"))["explicit.stat_653358410"]
		assert.are.same({
			{ text = "+1 to Level of all Wind Skill Gems", affix = "suffix", origin = "bloodmarked", level = 65 },
		}, ring.tiers)

		local belt = by_id(search("maximum life", "--category", "Belt"))["enchant.stat_3299347043"]
		assert.are.same({
			{ text = "+(30-40) to maximum Life", origin = "corrupted", level = 1 },
		}, belt.tiers)
	end)

	it("knows the mods that only an essence puts on a category", function()
		local gloves = by_id(search("increased critical damage bonus", "--category", "Gloves"))
		local mod = gloves["explicit.stat_3556824919"]
		assert.are.same({
			{
				text = "(25-29)% increased Critical Damage Bonus",
				affix = "suffix",
				origin = "essence",
				essence = "Essence of Hysteria",
				level = 45,
			},
		}, mod.tiers)
		assert.is_truthy(tablex.find(mod.categories, "Gloves"))
		local all = by_id(search("increased critical damage bonus"))["explicit.stat_3556824919"]
		assert.are.same(mod.categories, all.categories)
	end)

	it("lists the essence beside the tier that the category also rolls by itself", function()
		local belt = by_id(search("maximum life", "--category", "Belt"))["explicit.stat_3299347043"]
		local origins = {}
		for _, tier in ipairs(belt.tiers) do
			if tier.text == "+(30-39) to maximum Life" then
				origins[tier.origin] = tier.essence or true
			end
		end
		assert.are.same({ normal = true, essence = "Lesser Essence of the Body" }, origins)
	end)

	-- PoB names some types of base in another way in the file of essences.
	it("knows the essences of the types that PoB names in another way", function()
		for _, category in ipairs({ "Quarterstaff", "Trap", "TowerShield", "CrestShield" }) do
			local found = {}
			for _, mod in ipairs(search("e", "--category", category)) do
				for _, tier in ipairs(mod.tiers or {}) do
					found[tier.essence or ""] = true
				end
			end
			local name = category:find("Shield") and "Lesser Essence of the Body" or "Lesser Essence of Haste"
			assert.is_true(found[name], category)
		end
	end)

	-- PoB describes what this essence may give, not the mods, so the trade site does not have it.
	it("leaves out the affix and the trade id that PoB does not tell", function()
		local found
		for _, mod in ipairs(search("armour, evasion and energy shield", "--category", "Gloves")) do
			if not mod.tradeId then
				assert.is_nil(found)
				found = mod
			end
		end
		assert.are.equal("#% increased Armour, Evasion and Energy Shield", found.text)
		assert.are.equal("explicit", found.kind)
		assert.are.same({
			text = "(27-42)% increased Armour, Evasion and Energy Shield",
			origin = "essence",
			essence = "Lesser Essence of Enhancement",
			level = 1,
		}, tier_of(found, "(27-42)% increased Armour, Evasion and Energy Shield"))
	end)

	it("skips an essence whose mod is in none of PoB's files", function()
		local dir = support.temp_dir(finally)
		local exe = with_data(dir, {
			Essence = function(text)
				return (text:gsub('"CriticalMultiplier4"', '"NoSuchMod"'))
			end,
		})
		local args = { "mods", "increased critical damage bonus", "--category", "Gloves" }
		local result = support.run(args, { cwd = dir, exe = exe })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.is_nil(by_id(decode(result.stdout).mods)["explicit.stat_3556824919"])
	end)

	it("tells the names that the trade site has for one mod, each with its tier", function()
		local belt = by_id(search("legacy of", "--category", "Belt"))
		assert.are.same({
			tradeId = "explicit.stat_264262054|4",
			text = "Legacy of Diamond",
			kind = "explicit",
			categories = { "Belt" },
			tiers = { { text = "Legacy of Diamond", affix = "suffix", origin = "bloodmarked", level = 65 } },
		}, belt["explicit.stat_264262054|4"])
	end)

	it("finds the mods that only the trade site lists, after the others", function()
		local found = by_id(search("level of all fire skills"))
		assert.are.same({
			tradeId = "explicit.stat_599749213",
			text = "# to Level of all Fire Skills",
			kind = "explicit",
			categories = {},
		}, found["explicit.stat_599749213"])
		assert.are.same({}, search("level of all fire skills", "--category", "Amulet"))

		local site_only, last_other
		for position, mod in ipairs(search("level of all")) do
			if mod.tradeId == "explicit.stat_599749213" then
				site_only = position
			elseif #mod.categories > 0 then
				last_other = position
			end
		end
		assert.is_true(site_only > last_other)
	end)

	-- PoB's own table lacks the mods that roll on these bases, and lists the runes
	-- for any armour under Shield but not under each type of shield.
	it("knows the mods of shields and quarterstaves", function()
		local shields = { "Buckler", "CrestShield", "Shield", "Targe", "TowerShield" }
		local block = by_id(search("block chance (local)"))["explicit.stat_2481353198"]
		assert.are.same(shields, block.categories)
		for _, category in ipairs(shields) do
			local found = by_id(search("maximum life", "--category", category))
			assert.is_not_nil(found["explicit.stat_3299347043"], category)
			assert.is_not_nil(found["rune.stat_3299347043"], category)
			assert.is_nil(found["explicit.stat_983749596"], category)
		end

		-- A buckler is an evasion shield: it cannot roll Energy Shield.
		local buckler = by_id(search("maximum energy shield", "--category", "Buckler"))
		local crest = by_id(search("maximum energy shield", "--category", "CrestShield"))
		assert.is_nil(buckler["explicit.stat_4052037485"])
		assert.is_not_nil(crest["explicit.stat_4052037485"])

		local speed = by_id(search("attack speed (local)", "--category", "Quarterstaff"))
		assert.is_not_nil(speed["explicit.stat_210067635"])
	end)

	-- PoB's own table has no rune that goes only in gloves, and lacks the category
	-- when the rune also goes elsewhere.
	it("knows the runes of gloves", function()
		assert.are.same({
			tradeId = "rune.stat_681332047",
			text = "#% increased Attack Speed",
			kind = "rune",
			categories = { "Gloves" },
		}, by_id(search("increased attack speed", "--category", "Gloves"))["rune.stat_681332047"])
		local rage = by_id(search("rage on melee", "--category", "Gloves"))
		assert.is_not_nil(rage["rune.stat_2709367754"])
	end)

	it("knows the implicit mods of quarterstaves, shields and spears", function()
		local staff = by_id(search("melee strike range", "--category", "Quarterstaff"))
		assert.is_not_nil(staff["implicit.stat_548198834"])
		staff = by_id(search("block chance", "--category", "Quarterstaff"))
		assert.is_not_nil(staff["implicit.stat_1702195217"])

		assert.are.same({
			tradeId = "implicit.stat_955611304",
			text = "Maintain Ready Stance when you Parry",
			kind = "implicit",
			categories = { "Shield", "Targe" },
		}, by_id(search("maintain ready stance"))["implicit.stat_955611304"])
		-- The base has a "Grants Skill" line before this one.
		assert.are.same({
			tradeId = "implicit.stat_2763429652",
			text = "#% chance to Maim on Hit",
			kind = "implicit",
			categories = { "1HWeapon", "Spear" },
		}, by_id(search("chance to maim on hit"))["implicit.stat_2763429652"])
	end)

	-- The site writes these with a number and the game without one ("Always Poison
	-- on Hit with Attacks").
	it("knows the categories of a mod whose text in the game has no number", function()
		local poison = by_id(search("poison on hit with attacks", "--category", "Bow"))
		assert.are.same({ "2HWeapon", "Bow" }, poison["explicit.stat_3954735777"].categories)
		local bleeding = by_id(search("ambushing hits"))["implicit.stat_1811733220"]
		assert.are.same({ "1HWeapon", "Dagger" }, bleeding.categories)
		local intimidate = by_id(search("intimidate enemies in your presence"))["implicit.stat_3645995347"]
		assert.are.same({ "2HSword", "2HWeapon" }, intimidate.categories)
	end)

	it("knows the mods that roll on any flask or charm", function()
		local gained = by_id(search("increased charges gained"))["explicit.stat_3196823591"]
		assert.are.same({ "Charm", "LifeFlask", "ManaFlask" }, gained.categories)
	end)

	it("lists what a category has under the group that contains it", function()
		local groups = {
			["1HWeapon"] = { "1HAxe", "1HMace", "1HSword", "Claw", "Dagger", "Flail", "Sceptre", "Spear", "Wand" },
			["2HWeapon"] = { "2HAxe", "2HMace", "2HSword", "Bow", "Crossbow", "Quarterstaff", "Staff", "Talisman", "Trap" },
			Shield = { "Buckler", "CrestShield", "Targe", "TowerShield" },
			AnyJewel = { "BaseJewel", "RadiusJewel" },
		}
		local all = search("e")
		for group, members in pairs(groups) do
			for _, member in ipairs(members) do
				local count = 0
				for _, mod in ipairs(all) do
					if tablex.find(mod.categories, member) then
						count = count + 1
						assert.is_truthy(tablex.find(mod.categories, group), mod.text .. ": " .. member)
					end
				end
				assert.is_true(count > 0, member)
			end
		end
	end)

	it("exits 1 on an unknown category and lists the valid ones", function()
		local result = support.run({ "mods", "maximum life", "--category", "Hat" })
		assert.are.equal(1, result.code, result.stdout .. result.stderr)
		local error_output = decode(result.stdout).error
		assert.are.equal("unknown_category", error_output.code)
		assert.is_truthy(error_output.message:find("'Hat'", 1, true), error_output.message)
		for _, category in ipairs({ "1HMace", "Amulet", "AnyJewel", "Charm", "Helmet", "LifeFlask", "Ring", "Wand" }) do
			assert.is_truthy(error_output.message:find(category, 1, true), category .. ": " .. error_output.message)
		end
		assert.is_nil(error_output.message:find("tradeMod", 1, true), error_output.message)
	end)

	it("ignores case and the order of the words", function()
		local expected = search("maximum life")
		assert.is_true(#expected > 0)
		assert.are.same(expected, search("LIFE Maximum"))
	end)

	it("requires every word of the search", function()
		local found = by_id(search("maximum life leech"))
		assert.is_not_nil(found["explicit.stat_2714890129"])
		assert.is_nil(found["explicit.stat_3299347043"])
	end)

	it("takes the search as plain text, not as a pattern", function()
		local found = by_id(search("#% (local) block"))
		assert.are.equal("#% increased Block chance (Local)", found["enchant.stat_2481353198"].text)
		assert.are.same({}, search("maximum l.fe"))
	end)

	it("searches for a text that starts with a dash", function()
		local dash = search("--", "-")
		assert.is_true(#dash > 0)
		for _, mod in ipairs(dash) do
			assert.is_truthy(mod.text:find("-", 1, true), mod.text)
		end
		assert.are.same(dash, search("-"))
		assert.are.same({}, search("--", "-no such modifier"))
	end)

	it("lists a mod shared with a special jewel once, with the categories of both", function()
		local leech = by_id(search("leech is instant"))["explicit.stat_3561837752"]
		assert.are.equal("explicit", leech.kind)
		assert.are.same({ "AnyJewel" }, leech.categories)
	end)

	it("lists the anoints with the categories of the items that take one", function()
		local found = search("Allocates Burnout")
		assert.are.same({
			tradeId = "enchant.stat_2954116742|35324",
			text = "Allocates Burnout",
			kind = "anoint",
			categories = { "Amulet", "Chest", "Gloves", "Helmet" },
		}, by_id(found)["enchant.stat_2954116742|35324"])
		assert.are.same({ by_id(found)["enchant.stat_2954116742|35324"] },
			search("allocates burnout", "--category", "Amulet"))
		assert.are.same({}, search("Allocates Burnout", "--category", "Ring"))
	end)

	it("prints an empty list when nothing matches", function()
		local result = support.run({ "mods", "no such modifier" })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal('{"mods":[]}\n', result.stdout)
	end)

	it("exits 2 with a JSON error on wrong usage", function()
		local cases = {
			{ { "mods" }, "missing text" },
			{ { "mods", " " }, "missing text" },
			{ { "mods", "life", "mana" }, "unexpected argument 'mana'" },
			{ { "mods", "life", "--check" }, "unknown option '--check'" },
			{ { "mods", "life", "--category" }, "'--category' requires an argument" },
		}
		for _, case in ipairs(cases) do
			local result = support.run(case[1])
			assert.are.equal(2, result.code, case[2])
			local error_output = decode(result.stdout).error
			assert.are.equal("usage", error_output.code)
			assert.is_truthy(error_output.message:find(case[2], 1, true), error_output.message)
			assert.is_truthy(error_output.message:find("pob-agent mods <text>", 1, true), error_output.message)
		end
	end)

	it("needs only PoB's own data files, and says so when it cannot read them", function()
		local dir = support.temp_dir(finally)
		local exe = support.fake_root(dir)
		local function run()
			local result = support.run({ "mods", "maximum life" }, { cwd = dir, exe = exe })
			return result.code, decode(result.stdout)
		end

		local code, output = run()
		assert.are.equal(1, code)
		assert.are.equal("pob_missing", output.error.code)

		assert(support.mkdir(dir .. "/pob/src/Data"))
		support.write(dir .. "/pob/src/HeadlessWrapper.lua", "")
		code, output = run()
		assert.are.equal(1, code)
		assert.are.equal("pob_data_failed", output.error.code)

		-- Nothing of PoB but its data files.
		assert(os.remove(dir .. "/pob/src/Data"))
		support.shell("ln", "-s", support.root .. "/pob/src/Data", dir .. "/pob/src/Data")
		code, output = run()
		assert.are.equal(0, code)
		assert.are.same(search("maximum life"), output.mods)
	end)

	it("reads a data file that starts with #@ and prints, keeping one JSON document", function()
		local dir = support.temp_dir(finally)
		local exe = with_data(dir, {
			QueryMods = function(text)
				return "#@ SimpleGraphic\nprint('loading', 'mods')\n" .. text
			end,
		})
		local result = support.run({ "mods", "maximum life" }, { cwd = dir, exe = exe })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.same(search("maximum life"), decode(result.stdout).mods)
		assert.are.equal("loading\tmods\n", result.stderr)
	end)

	-- The added mods roll on targes: one type the tool does not know, one without
	-- a type and one without trade ids.
	it("skips the mods it cannot place in the trade data", function()
		local dir = support.temp_dir(finally)
		local rolls = 'weightKey = { "default" }, weightVal = { 1 }'
		local exe = with_data(dir, {
			ModVeiled = function(text)
				return support.replace(text, "return {", "return {\n"
					.. '["New1"] = { type = "Unheard", ' .. rolls .. ", tradeHashes = { [983749596] = {} } },\n"
					.. '["New2"] = { ' .. rolls .. ", tradeHashes = { [983749596] = {} } },\n"
					.. '["New3"] = { type = "Prefix", ' .. rolls .. " },\n")
			end,
			ModRunes = function(text)
				return support.replace(text, "return {",
					'return {\n["New Rune"] = { armour = { type = "Rune" } },\n')
			end,
		})
		local result = support.run({ "mods", "maximum life" }, { cwd = dir, exe = exe })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.same(search("maximum life"), decode(result.stdout).mods)
	end)
end)
