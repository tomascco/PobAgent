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
			categories = { "Amulet", "Belt", "Boots", "Buckler", "Chest", "CrestShield", "Gloves", "Helmet", "Ring",
				"Shield", "Targe", "TowerShield" },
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
			assert.are.same(all[id], mod)
			assert.is_truthy(tablex.find(mod.categories, "Ring"), id)
		end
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
						assert.is_truthy(tablex.find(mod.categories, group), mod.tradeId .. ": " .. member)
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
		assert.are.same(found, search("allocates burnout", "--category", "Amulet"))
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
