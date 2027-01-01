local dkjson = require("dkjson")
local dir = require("pl.dir")
local path = require("pl.path")
local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local with_item, with_jewel, build_file = support.with_item, support.with_jewel, support.build_file
local stats_of, changes_by_stat, assert_changes = trade_site.stats_of, trade_site.changes_by_stat,
	trade_site.assert_changes

after_each(support.clean_up)

-- The file of a request with the changes.
local function request_file(changes)
	local target = support.temp_dir(support.on_cleanup) .. "/request.json"
	support.write(target, dkjson.encode({ changes = setmetatable(changes, { __jsontype = "array" }) }))
	return target
end

-- Runs `simulate` once per case, `{ changes, build = }`, on the fixture unless it has a `build`.
local function run_cases(cases)
	return support.run_all(tablex.imap(function(case)
		return { { "simulate", case.build or support.fixture, "--request", request_file(case[1]) } }
	end, cases))
end

local function simulate_all(cases)
	return tablex.imap(trade_site.output_of, run_cases(cases))
end

local function simulate(changes, build)
	return simulate_all({ { changes, build = build } })[1]
end

-- Fails unless each output changes what `stats` prints for the build before into what it prints
-- for the one at the same place of `after`.
local function assert_same_as_stats(before, after, outputs)
	local printed = stats_of(tablex.insertvalues({ before }, after))
	for index, output in ipairs(outputs) do
		assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(output))
	end
end

-- The fixture, to change the lines of its items: with the line ends of the texts here and without
-- the rolls that it has by the number of the line, which the lines have too.
local fixture_xml = support.fixture_xml:gsub("\r", ""):gsub("%s*<ModRange [^>]*/>", "")

local ring = "Rarity: Rare\nDoom Loop\nSapphire Ring\nImplicits: 1\n+25% to Cold Resistance\n"
	.. "+90 to maximum Life\n+30% to Fire Resistance"
local helmet = "Rarity: Rare\nDoom Crown\nIron Crown\nQuality: 12\nSockets: S\nImplicits: 0\n+70 to maximum Life"
local jewel = "Rarity: Rare\nDoom Eye\nTime-Lost Diamond\nRadius: Large\nImplicits: 0\n"
	.. "Notable Passive Skills in Radius also grant 2% increased maximum Life"

describe("pob-agent simulate", function()
	it("equips items, one or more together, as `stats` sees them in the build", function()
		local outputs = simulate_all({
			{ { { slot = "Ring 1", item = ring } } },
			{ { { slot = "Ring 1", item = ring }, { slot = "Helmet", item = helmet } } },
			{ { { slot = "Jewel 61419", item = jewel } } },
			{ { { slot = "Amulet", empty = true } } },
		})
		assert_same_as_stats(support.fixture_xml, {
			with_item("Ring 1", ring),
			with_item("Helmet", helmet, with_item("Ring 1", ring), 98),
			with_jewel("61419", jewel),
			(support.fixture_xml:gsub('itemId="11"', 'itemId="0"')),
		}, outputs)
		assert.are.same({ name = "gui-build" }, outputs[1].build)
		assert.are.same({ { slot = "Ring 1", item = "Doom Loop, Sapphire Ring",
			replaced = "Sorrow Twirl, Sapphire Ring" } }, outputs[1].applied)
		assert.are.same({ { slot = "Jewel 61419", item = "Doom Eye, Time-Lost Diamond" } }, outputs[3].applied)
		assert.are.same({ { slot = "Amulet", replaced = "Fireflower, Solar Amulet" } }, outputs[4].applied)
		assert.is_nil(outputs[1].warnings)
	end)

	it("takes an empty list of mods as no change of them", function()
		local outputs = simulate_all({
			{ { { slot = "Amulet", empty = true, addMods = {} } } },
			{ { { slot = "Amulet", empty = true } } },
			-- The game does not let it be changed, which a warning says of any change.
			{ { { slot = "Ring 1", item = ring .. "\nCorrupted", addMods = {}, removeMods = {} } } },
			{ { { slot = "Ring 1", item = ring .. "\nCorrupted" } } },
			{ { { slot = "Ring 1", addMods = { "+10% to Chaos Resistance" }, removeMods = {} } } },
			{ { { slot = "Ring 1", addMods = { "+10% to Chaos Resistance" } } } },
		})
		for index = 1, #outputs, 2 do
			assert.are.same(outputs[index + 1], outputs[index])
		end
	end)

	it("changes the runes, the quality and the anoints of the item in the slot", function()
		local storm = "Rune: Greater Storm Rune\n"
		-- The gloves have one socket and quality 8; their base takes three sockets.
		local gloves = support.replace(fixture_xml, "Quality: 8\nSockets: S\n" .. storm,
			"Quality: 20\nSockets: S S\nRune: Greater Body Rune\nRune: Greater Desert Rune\n")
		local amulet = support.replace(fixture_xml, "Allocates Chakra of Sight", "Allocates Pure Energy")
		local outputs = simulate_all({
			{ { { slot = "Gloves", quality = 20, runes = { "Greater Body Rune", "Greater Desert Rune" } } } },
			{ { { slot = "Amulet", anoints = { "pure energy" } } } },
			{ { { slot = "Boots", runes = {} } } },
			{ { { slot = "Amulet", anoints = {} } } },
		})
		assert_same_as_stats(fixture_xml, { gloves, amulet,
			support.replace(fixture_xml, "Sockets: S\n" .. storm .. "LevelReq: 33", "Sockets: S\nLevelReq: 33")
				:gsub("{enchant}{rune}%+18%% to Lightning Resistance\n({tags:speed})", "%1"),
			support.replace(fixture_xml, "Implicits: 2\n{enchant}Allocates Chakra of Sight\n", "Implicits: 1\n"),
		}, outputs)
		assert.are.same({ {
			slot = "Gloves", item = "Grim Grasp, Bound Cuffs", quality = { before = 8, after = 20 },
			runes = { before = { "Greater Storm Rune" }, after = { "Greater Body Rune", "Greater Desert Rune" } },
			sockets = { before = 1, after = 2 },
		} }, outputs[1].applied)
		assert.is_nil(outputs[1].warnings)
		assert.are.same({ { slot = "Amulet", item = "Fireflower, Solar Amulet",
			anoints = { before = { "Chakra of Sight" }, after = { "Pure Energy" } } } }, outputs[2].applied)
	end)

	it("adds mods to the item in the slot and takes out the one that has the text", function()
		local life = "{tags:resource,life}{prefix}{range:1}+(20-29) to maximum Life\n"
		local added = support.replace(fixture_xml, life, "+100 to maximum Life\n+12% to Chaos Resistance\n")
		local outputs = simulate_all({
			{ { { slot = "Ring 1", removeMods = { "to Maximum Life" },
				addMods = { "+100 to maximum Life", "+12% to Chaos Resistance" } } } },
			-- By the text of the item too, whose value is in a range.
			{ { { slot = "Ring 1", removeMods = { "+(20-29) to maximum Life" } } } },
			{ { { slot = "Ring 1", addMods = { "+1 to maximum Life" } },
				{ slot = "Ring 1", removeMods = { "+1 to maximum Life" } } } },
		})
		assert.are.same({ { slot = "Ring 1", item = "Sorrow Twirl, Sapphire Ring",
			removedMods = { "+29 to maximum Life" },
			addedMods = { "+100 to maximum Life", "+12% to Chaos Resistance" } } }, outputs[1].applied)
		assert_same_as_stats(fixture_xml, { added, (support.replace(fixture_xml, life, "")),
			fixture_xml }, outputs)
		assert.are.same({}, outputs[3].changes)
	end)

	it("counts the tags of an added mod", function()
		-- As in the spec of `trade`: the bonus for the fifth item with a life mod is 6% increased Life.
		local build = build_file(support.replace(with_jewel("61419", "Rarity: Unique\nPale Sovereign's Demand\n"
			.. "Diamond\nImplicits: 0\nGrants Greater Vitae Affinity\nCorrupted"),
			'<Slot itemId="18"', '<Slot itemId="0"'))
		local outputs = simulate_all({
			{ { { slot = "Ring 1", removeMods = { "to maximum Life" }, addMods = { "+29 to maximum Life" } } }, build = build },
			{ { { slot = "Ring 1", removeMods = { "to maximum Life", "Life Regeneration" },
				addMods = { "{tags:life}+29 to maximum Life" } } }, build = build },
			{ { { slot = "Ring 1", removeMods = { "to maximum Life", "Life Regeneration" },
				addMods = { "+29 to maximum Life" } } }, build = build },
		})
		assert.is_nil(changes_by_stat(outputs[1])["Spec:LifeInc"])
		assert.is_nil(changes_by_stat(outputs[2])["Spec:LifeInc"])
		local increased = changes_by_stat(outputs[3])["Spec:LifeInc"]
		assert.are.equal(increased.before - 6, increased.after)
	end)

	it("changes the new item too, and applies the changes of one slot in order", function()
		local outputs = simulate_all({
			{ { { slot = "Helmet", item = helmet, quality = 20, runes = { "Greater Body Rune" },
				addMods = { "+30 to Intelligence" } } } },
			{ { { slot = "Helmet", quality = 5 }, { slot = "Helmet", item = helmet }, { slot = "Helmet", quality = 20 },
				{ slot = "Helmet", addMods = { "+30 to Intelligence" } },
				{ slot = "Helmet", runes = { "Greater Body Rune" } } } },
		})
		local same = with_item("Helmet", (helmet:gsub("12\nSockets: S", "20\nSockets: S\nRune: Greater Body Rune"))
			.. "\n+30 to Intelligence")
		assert_same_as_stats(support.fixture_xml, { same, same }, outputs)
		assert.are.same({ before = 12, after = 20 }, outputs[1].applied[1].quality)
		assert.are.equal(5, #outputs[2].applied)
	end)

	it("changes a corrupted item and warns of it", function()
		local output = simulate({ { slot = "Helmet", quality = 0 }, { slot = "Ring 1", addMods = { "+5 to Spirit" } } })
		assert.are.same({ "'changes[0]' changes Horror Corona, Ancestral Tiara, which is corrupted: "
			.. "the game does not allow it" }, output.warnings)
		assert.is_true(changes_by_stat(output).TotalEHP.after < changes_by_stat(output).TotalEHP.before)
	end)

	it("warns of an anoint that has no recipe", function()
		local outputs = simulate_all({
			{ { { slot = "Amulet", anoints = { "Pure Energy" } } } },
			{ { { slot = "Amulet", anoints = { "Beef" } } } },
		})
		-- The amulet of the fixture is corrupted.
		local corrupted = "'changes[0]' changes Fireflower, Solar Amulet, which is corrupted: the game does not allow it"
		assert.are.same({ corrupted,
			"'changes[0].anoints' has Pure Energy, which has no recipe: the game does not allow it" }, outputs[1].warnings)
		assert.are.same({ corrupted }, outputs[2].warnings)
	end)

	it("keeps the runes that are bound to their socket and warns of it", function()
		local bound = helmet:gsub("Sockets: S", "Sockets: S S\nRune: Astrid's Creativity\nRune: Greater Storm Rune")
		local output = simulate({ { slot = "Helmet", item = bound }, { slot = "Helmet", runes = { "Greater Body Rune" } } })
		assert.are.same({ before = { "Astrid's Creativity", "Greater Storm Rune" },
			after = { "Astrid's Creativity", "Greater Body Rune" } }, output.applied[2].runes)
		assert.are.same({ "Doom Crown, Iron Crown keeps what is bound to its sockets, besides 'changes[1].runes': "
			.. "Astrid's Creativity" }, output.warnings)
	end)

	it("warns of a bound rune that stays besides an equal one that the change names", function()
		local bound = helmet:gsub("Sockets: S", "Sockets: S S\nRune: Astrid's Creativity\nRune: Astrid's Creativity")
		local outputs = simulate_all({
			{ { { slot = "Helmet", item = bound, runes = { "Astrid's Creativity" } } } },
			{ { { slot = "Helmet", item = bound, runes = { "Astrid's Creativity", "Astrid's Creativity" } } } },
		})
		assert.are.same({ "Doom Crown, Iron Crown keeps what is bound to its sockets, besides 'changes[0].runes': "
			.. "Astrid's Creativity" }, outputs[1].warnings)
		assert.is_nil(outputs[2].warnings)
	end)

	it("warns of the line of a new item that PoB does not understand, unless the change takes it out", function()
		local odd_ring = ring .. "\n+5 to Splendid Nonsense"
		local outputs = simulate_all({
			{ { { slot = "Ring 1", item = odd_ring } } },
			{ { { slot = "Ring 1", item = odd_ring, removeMods = { "Splendid Nonsense" } } } },
		})
		local expected = with_item("Ring 1", ring)
		assert_same_as_stats(support.fixture_xml, { expected, expected }, outputs)
		assert.are.same({ "PoB does not understand, and does not count, these lines of Doom Loop, Sapphire Ring in "
			.. "'changes[0].item': +5 to Splendid Nonsense" }, outputs[1].warnings)
		assert.is_nil(outputs[2].warnings)
	end)

	it("keeps the skills that the changed item grants, with their supports", function()
		-- The wand grants Shard of Winter, whose socket group names the item.
		local changed = support.replace(support.fixture_xml, "Rune: Hedgewitch Assandra&apos;s Rune of Wisdom",
			"Rune: Greater Iron Rune")
		local output = simulate({ { slot = "Weapon 1", runes = { "Greater Iron Rune" } } })
		assert_same_as_stats(support.fixture_xml, { changed }, { output })
	end)

	it("says what the build stops meeting", function()
		local output = simulate({ { slot = "Weapon 1", item = "Rarity: Rare\nDoom Bow\nGemini Bow\nImplicits: 0" } })
		assert.are.same({ "Dexterity" }, output.unmet)
	end)

	it("takes out what does not fit beside the new item, as PoB does, and warns of it", function()
		local bow = "Rarity: Rare\nDoom Bow\nGemini Bow\nImplicits: 0"
		local maul = "Rarity: Rare\nDoom Maul\nGiant Maul\nImplicits: 0"
		local quiver = "Rarity: Rare\nDoom Quiver\nBroadhead Quiver\nImplicits: 0\n+50 to maximum Life"
		local outputs = simulate_all({
			{ { { slot = "Weapon 1", item = bow } } },
			{ { { slot = "Weapon 1", item = maul } } },
			-- In any order, since they are worn together.
			{ { { slot = "Weapon 2", item = quiver }, { slot = "Weapon 1", item = bow } } },
		})
		assert_same_as_stats(support.fixture_xml, { with_item("Weapon 1", bow), with_item("Weapon 1", maul),
			with_item("Weapon 2", quiver, with_item("Weapon 1", bow), 98) }, outputs)
		assert.are.same({ "Sunsplinter, Array Buckler no longer counts: with the changes it does not fit in 'Weapon 2'" },
			outputs[1].warnings)
		assert.are.same({ "Sunsplinter, Array Buckler still counts, but with the changes it does not fit in 'Weapon 2'" },
			outputs[2].warnings)
		assert.is_nil(outputs[3].warnings)
	end)

	it("warns of a changed item that still counts beside one that it does not fit with", function()
		local maul = "Rarity: Rare\nDoom Maul\nGiant Maul\nImplicits: 0"
		local output = simulate({ { slot = "Weapon 2", addMods = { "+50 to maximum Life" } },
			{ slot = "Weapon 1", item = maul } })
		assert.are.same({ "Sunsplinter, Array Buckler still counts, but with the changes it does not fit in 'Weapon 2'" },
			output.warnings)
	end)

	it("leaves the build file as it was", function()
		local build = build_file(support.fixture_xml)
		simulate({ { slot = "Ring 1", item = ring } }, build)
		assert.are.equal(support.fixture_xml, support.read(build))
		assert.are.same({ build }, dir.getfiles(path.dirname(build)))
	end)

	it("has the jewel sockets of the items under the names of `trade`", function()
		local socketed = ring:gsub("Implicits", "Sockets: J\nImplicits")
		local ruby = "Rarity: Rare\nDoom Eye\nRuby\nImplicits: 0\n10% increased maximum Life"
		local outputs = simulate_all({
			{ { { slot = "Ring 1", item = socketed }, { slot = "Ring 1 Jewel Socket 1", item = ruby } } },
			{ { { slot = "Ring 1", item = socketed } } },
		})
		local increased = changes_by_stat(outputs[1])["Spec:LifeInc"]
		assert.are.equal(increased.before + 10, increased.after)
		assert.is_nil(changes_by_stat(outputs[2])["Spec:LifeInc"])
		local err = support.error_of(run_cases({ { { { slot = "Ring 1 Jewel Socket 1", item = ruby } } } })[1])
		assert.are.equal("invalid_request", err.code)
	end)
end)

-- A build with the fixture's two charms active and a belt with a slot for each, and a belt that
-- has only the slot of its base.
local function build_with_charms()
	local belt = "Rarity: Rare\nDoom Strap\nRawhide Belt\nImplicits: 1\nHas 2 Charm Slots"
	local xml = with_item("Belt", belt):gsub('(name="Charm [12]")', '%1 active="true"')
	return build_file(xml), "Rarity: Rare\nDoom Cord\nRawhide Belt\nImplicits: 0"
end

-- The fixture's Elemental Weakness with the given level and quality.
local function with_elemental_weakness(level, quality)
	return support.replace(support.fixture_xml,
		'gemId="Metadata/Items/Gem/SkillGemElementalWeakness" level="18" nameSpec="Elemental Weakness" quality="0"',
		'gemId="Metadata/Items/Gem/SkillGemElementalWeakness" level="' .. level
			.. '" nameSpec="Elemental Weakness" quality="' .. quality .. '"')
end

-- The fixture with the gem disabled, given the end of its id.
local function without_gem(id)
	local gem = 'gemId="Metadata/Items/Gem/' .. id .. '"'
	return support.replace(support.fixture_xml, 'enabled="true" ' .. gem, 'enabled="false" ' .. gem)
end

-- What `applied` tells of a gem: its level, its quality and its state, each as `{ before, after }`.
local function applied_gem(name, level, quality, enabled)
	return {
		gem = name,
		level = { before = level[1], after = level[2] },
		quality = { before = quality[1], after = quality[2] },
		enabled = { before = enabled[1], after = enabled[2] },
	}
end

describe("a gem in pob-agent simulate", function()
	it("changes its level, its quality and whether it is enabled", function()
		local outputs = simulate_all({
			{ { { gem = "Elemental Weakness", level = 21 } } },
			{ { { gem = "Elemental Weakness", quality = 20 } } },
			{ { { gem = "Elemental Weakness", level = 21, quality = 20 } } },
			{ { { gem = "Doedre's Undoing", enabled = false } } },
			{ { { gem = "Elemental Weakness", enabled = false } } },
		})
		assert_same_as_stats(support.fixture_xml, {
			with_elemental_weakness(21, 0),
			with_elemental_weakness(18, 20),
			with_elemental_weakness(21, 20),
			without_gem("SupportGemDoedresUndoing"),
			without_gem("SkillGemElementalWeakness"),
		}, outputs)
		local on = { true, true }
		assert.are.same({
			{ applied_gem("Elemental Weakness", { 18, 21 }, { 0, 0 }, on) },
			{ applied_gem("Elemental Weakness", { 18, 18 }, { 0, 20 }, on) },
			{ applied_gem("Elemental Weakness", { 18, 21 }, { 0, 20 }, on) },
			{ applied_gem("Doedre's Undoing", { 1, 1 }, { 0, 0 }, { true, false }) },
			{ applied_gem("Elemental Weakness", { 18, 18 }, { 0, 0 }, { true, false }) },
		}, tablex.imap(function(output) return output.applied end, outputs))
		assert.is_nil(outputs[1].warnings)
	end)

	it("tells that the gem it changes is disabled", function()
		local output = simulate({ { gem = "Elemental Weakness", level = 21 } },
			build_file(without_gem("SkillGemElementalWeakness")))
		assert.are.same({ applied_gem("Elemental Weakness", { 18, 21 }, { 0, 0 }, { false, false }) }, output.applied)
	end)

	it("is told not to count when its group is disabled or PoB does not know it", function()
		-- The change of one gem and the build with its group, or its name, as it is in the XML.
		local function build_with(pattern, replacement)
			local xml, count = support.fixture_xml:gsub(pattern, replacement)
			assert.are.equal(1, count)
			return build_file(xml)
		end
		local despair = { { gem = "Despair", level = 21 } }
		local outputs = simulate_all({
			{ despair,
				build = build_with('(<Skill enabled=)"true"([^>]*>%s*<Gem [^>]*nameSpec="Despair")', '%1"false"%2') },
			{ { { gem = "Strange Curse", level = 99 } },
				build = build_with('gemId="[^"]*" (level="%d+") nameSpec="Despair" (quality="%d+") skillId="[^"]*"',
					'%1 nameSpec="Strange Curse" %2') },
			{ despair },
		})
		assert.are.same({ "Despair does not count: its group is disabled in the build" }, outputs[1].warnings)
		assert.are.same({}, outputs[1].changes)
		assert.are.same({ "Strange Curse does not count: PoB does not know it" }, outputs[2].warnings)
		assert.are.same({}, outputs[2].changes)
		assert.is_nil(outputs[3].warnings)
	end)

	it("chooses among gems of the same name with `in`, and refuses without it", function()
		local lifetap = 'enabled="true" gemId="Metadata/Items/Gems/SupportGemLifetap" level="1" nameSpec="Lifetap" '
			.. 'quality="0"'
		local without_first = support.replace(support.fixture_xml, lifetap,
			'enabled="false" gemId="Metadata/Items/Gems/SupportGemLifetap" level="1" nameSpec="Lifetap" quality="0"')
		local output = simulate({ { gem = "Lifetap", ["in"] = "Elemental Weakness", enabled = false } })
		assert_same_as_stats(support.fixture_xml, { without_first }, { output })
		assert.are.same({ applied_gem("Lifetap", { 1, 1 }, { 0, 0 }, { true, false }) }, output.applied)

		local err = support.error_of(run_cases({ { { { gem = "Lifetap", enabled = false } } } })[1])
		assert.are.equal("invalid_request", err.code)
		assert.is_truthy(err.message:find("changes[0].gem", 1, true), err.message)
		assert.is_truthy(err.message:find("Elemental Weakness", 1, true), err.message)
		assert.is_truthy(err.message:find("Despair", 1, true), err.message)

		local in_err = support.error_of(run_cases({ { { { gem = "Lifetap", ["in"] = "Nope", enabled = false } } } })[1])
		assert.are.equal("invalid_request", in_err.code)
		assert.is_truthy(in_err.message:find("changes[0].in", 1, true), in_err.message)
		assert.is_truthy(in_err.message:find("Elemental Weakness", 1, true), in_err.message)
		assert.is_truthy(in_err.message:find("Despair", 1, true), in_err.message)

		local ambiguous = support.error_of(run_cases({ { { { gem = "Efficiency II",
			["in"] = "Magnified Area II", level = 2 } } } })[1])
		assert.are.equal("invalid_request", ambiguous.code)
		assert.is_truthy(ambiguous.message:find("changes[0].in", 1, true), ambiguous.message)
		assert.is_truthy(ambiguous.message:find("Efficiency II", 1, true), ambiguous.message)
	end)

	it("refuses a gem that is in the same group more than once", function()
		local cascade = 'gemId="Metadata/Items/Gem/SupportGemSpellCascade" level="1" nameSpec="Spell Cascade" quality="0" '
			.. 'skillId="SupportSpellCascadePlayer" variantId="SpellCascadeSupport"'
		local lifetap = 'gemId="Metadata/Items/Gems/SupportGemLifetap" level="1" nameSpec="Lifetap" quality="0" '
			.. 'skillId="SupportBloodMagicPlayer" variantId="BloodMagicSupport"'
		local build = build_file(support.replace(support.fixture_xml, cascade, lifetap))
		local err = support.error_of(run_cases({
			{ { { gem = "Lifetap", ["in"] = "Elemental Weakness", enabled = false } }, build = build },
		})[1])
		assert.are.equal("invalid_request", err.code)
		assert.is_truthy(err.message:find("'changes[0].gem' 'Lifetap' is in the same group more than once: "
			.. "Elemental Weakness, Doedre's Undoing, Imminent Doom, Efficiency II, Lifetap, Lifetap", 1, true), err.message)
	end)

	it("refuses a gem that the build does not have and lists those it has", function()
		local err = support.error_of(run_cases({ { { { gem = "Fireball", level = 21 } } } })[1])
		assert.are.equal("invalid_request", err.code)
		assert.is_truthy(err.message:find("changes[0].gem", 1, true), err.message)
		assert.is_truthy(err.message:find("Fireball", 1, true), err.message)
		assert.is_truthy(err.message:find("Elemental Weakness", 1, true), err.message)
		assert.is_truthy(err.message:find("Doedre's Undoing", 1, true), err.message)
	end)

	it("refuses a gem that the build is granted, but not its supports", function()
		local cases = {
			{ "Shard of Winter", "granted by the item 'Golem Spell, Frigid Wand'" },
			{ "Life Remnants", "granted by the passive tree" },
			{ "Parry", "granted by PoB" },
		}
		local results = run_cases(tablex.imap(function(case)
			return { { { gem = case[1], level = 3 } } }
		end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal("invalid_request", err.code)
			assert.is_truthy(err.message:find("'changes[0].gem' '" .. case[1] .. "'", 1, true), err.message)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
		end

		local output = simulate({ { gem = "Remnant Potency", ["in"] = "Life Remnants", enabled = false } })
		assert.are.same({ applied_gem("Remnant Potency", { 1, 1 }, { 0, 0 }, { true, false }) }, output.applied)
	end)

	it("refuses a level that the gem does not have", function()
		local cases = {
			{ "Elemental Weakness", 41, "its levels are 1 to 40" },
			{ "Spell Cascade", 5, "its only level is 1" },
		}
		local results = run_cases(tablex.imap(function(case)
			return { { { gem = case[1], level = case[2] } } }
		end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal("invalid_request", err.code)
			assert.is_truthy(err.message:find("'changes[0].level'", 1, true), err.message)
			assert.is_truthy(err.message:find(case[3], 1, true), err.message)
		end

		local output = simulate({ { gem = "Elemental Weakness", level = 40 } })
		assert_same_as_stats(support.fixture_xml, { with_elemental_weakness(40, 0) }, { output })
	end)

	it("changes gems and items together", function()
		local output = simulate({
			{ gem = "Elemental Weakness", level = 21 },
			{ slot = "Ring 1", item = ring },
		})
		assert_same_as_stats(support.fixture_xml, { with_item("Ring 1", ring, with_elemental_weakness(21, 0)) }, { output })
		assert.are.same(applied_gem("Elemental Weakness", { 18, 21 }, { 0, 0 }, { true, true }), output.applied[1])
		assert.are.equal("Ring 1", output.applied[2].slot)
	end)
end)

describe("a charm in pob-agent simulate", function()
	it("is told when the new belt has no slot for it", function()
		local build, bare_belt = build_with_charms()
		local output = simulate({ { slot = "Belt", item = bare_belt } }, build)
		assert.are.same({
			"Sunny Thawing Charm of the Copious no longer counts: 'Charm 2' is over the limit of charms in use, 1",
		}, output.warnings)
	end)

	it("is told not to count when it is changed and the new belt has no slot for it", function()
		local build, bare_belt = build_with_charms()
		local outputs = simulate_all({
			{ { { slot = "Charm 2", quality = 20 }, { slot = "Belt", item = bare_belt } }, build = build },
			{ { { slot = "Charm 2", quality = 20 } }, build = build },
		})
		assert.are.same({
			"Sunny Thawing Charm of the Copious does not count: 'Charm 2' is over the limit of charms in use, 1",
		}, outputs[1].warnings)
		assert.is_nil(outputs[2].warnings)
	end)

	it("is told not to count in a slot that is not active or that the belt does not have", function()
		local charm = "Rarity: Normal\nThawing Charm"
		local build, bare_belt = build_with_charms()
		local outputs = simulate_all({
			-- The charms of the fixture are not active.
			{ { { slot = "Charm 2", quality = 20 }, { slot = "Charm 2", quality = 10 } } },
			-- With the slot of its base, the belt has two.
			{ { { slot = "Charm 3", item = charm } }, build = build_file((support.read(build)
				:gsub('name="Charm 3"', '%0 active="true"'):gsub("Has 2 Charm Slots", "Has 1 Charm Slot"))) },
			{ { { slot = "Charm 2", item = charm }, { slot = "Belt", item = bare_belt } }, build = build },
			{ { { slot = "Charm 2", item = charm } }, build = build },
		})
		assert.are.same({ "Sunny Thawing Charm of the Copious does not count: 'Charm 2' is not active in the build" },
			outputs[1].warnings)
		assert.are.same({ "Thawing Charm does not count: 'Charm 3' is over the limit of charms in use, 2" },
			outputs[2].warnings)
		assert.are.same({ "Thawing Charm does not count: 'Charm 2' is over the limit of charms in use, 1" },
			outputs[3].warnings)
		assert.is_nil(outputs[4].warnings)
	end)
end)

describe("a jewel over its limit in pob-agent simulate", function()
	local limited = "Rarity: Unique\nThe Adorned\nDiamond\nLimited to: 1\nImplicits: 0\n"
		.. "10% increased maximum Life"

	it("is told not to count, be it the new one or the one that was there", function()
		local outputs = simulate_all({
			{ { { slot = "Jewel 32763", item = limited } }, build = build_file(with_jewel("61419", limited)) },
			{ { { slot = "Jewel 61419", item = limited } }, build = build_file(with_jewel("32763", limited)) },
			{ { { slot = "Jewel 61419", item = limited }, { slot = "Jewel 32763", item = limited } } },
			{ { { slot = "Jewel 61419", item = limited } } },
		})
		-- PoB counts the one whose socket comes first.
		local reason = "'Jewel 61419' is over the limit of such jewels, 1"
		assert.are.same({ "The Adorned, Diamond no longer counts: " .. reason }, outputs[1].warnings)
		assert.are.same({ "The Adorned, Diamond does not count: " .. reason }, outputs[2].warnings)
		assert.are.same({}, outputs[2].changes)
		assert.are.same({ "The Adorned, Diamond does not count: " .. reason }, outputs[3].warnings)
		assert.is_nil(outputs[4].warnings)
	end)

	it("is told not to count when it is changed and a new one takes its place", function()
		local output = simulate({
			{ slot = "Jewel 61419", addMods = { "+10 to maximum Life" } }, { slot = "Jewel 32763", item = limited },
		}, build_file(with_jewel("61419", limited)))
		assert.are.same({ "The Adorned, Diamond does not count: 'Jewel 61419' is over the limit of such jewels, 1" },
			output.warnings)
	end)
end)

-- A run of `trade` that finds the listings, and the file with what it printed.
local function saved_search(fields, listings)
	local search = trade_site.search_all({ { trade_site.handmade_box(listings), fields = fields } })[1]
	local target = support.temp_dir(support.on_cleanup) .. "/result.json"
	support.write(target, search.stdout)
	return trade_site.output_of(search), target
end

-- Fails unless the change of the listing gives what `trade` printed for it.
local function assert_same_as_listing(listing, output)
	local expected, found = changes_by_stat(listing), changes_by_stat(output)
	assert.are.same(tablex.map(function() return true end, expected), tablex.map(function() return true end, found))
	for stat, change in pairs(expected) do
		support.assert_near(change.before, found[stat].before, stat)
		support.assert_near(change.after, found[stat].after, stat)
	end
	assert.are.same(listing.unmet, output.unmet)
end

describe("a listing in pob-agent simulate", function()
	it("is equipped by its position, adjusted as `trade` does", function()
		local crown = { typeLine = "Iron Crown", implicitMods = {} }
		local helmets, helmet_file = saved_search('"slot": "Helmet"', {
			trade_site.listing("bare", crown),
			trade_site.listing("full", tablex.merge(crown, { sockets = { { group = 0, type = "rune" } },
				runeMods = { { description = "+90 to maximum Life" } }, corrupted = true }, true)),
		})
		-- The fixture's own amulet has an anoint.
		local amulets, amulet_file = saved_search('"slot": "Amulet"', {
			trade_site.listing("amulet", { typeLine = "Amber Amulet", implicitMods = {} }),
		})
		local outputs = simulate_all({
			{ { { slot = "Helmet", listing = { result = helmet_file, position = 1 } } } },
			{ { { slot = "Helmet", listing = { result = helmet_file, position = 2 } } } },
			{ { { slot = "Amulet", listing = { result = amulet_file, position = 1 } } } },
			{ { { slot = "Helmet", listing = { result = helmet_file, position = 1 }, quality = 10 } } },
		})
		assert_same_as_listing(helmets.listings[1], outputs[1])
		assert_same_as_listing(helmets.listings[2], outputs[2])
		assert_same_as_listing(amulets.listings[1], outputs[3])

		local bare = trade_site.by_seller(helmets).bare
		local entry = outputs[tablex.find(helmets.listings, bare)].applied[1]
		assert.are.same({ seller = "Seller of bare", price = { amount = 1.5, currency = "divine" } }, entry.listing)
		assert.are.same({ before = 0, after = 20 }, entry.quality)
		assert.are.same(bare.adjusted.runes, entry.runes)
		assert.are.same(bare.adjusted.sockets, entry.sockets)
		assert.are.same({ before = {}, after = { "Chakra of Sight" } }, outputs[3].applied[1].anoints)
		assert.are.same({ before = 0, after = 10 }, outputs[4].applied[1].quality)
	end)

	it("is found from the current folder", function()
		local _, target = saved_search(nil, { trade_site.listing("ring") })
		local request = request_file({ { slot = "Ring 1", listing = { result = "result.json", position = 1 } } })
		local result = support.run({ "simulate", support.fixture, "--request", request }, { cwd = path.dirname(target) })
		assert.are.equal("Doom Loop, Sapphire Ring", trade_site.output_of(result).applied[1].item)
	end)

	it("gives the errors of `open` when the saved result cannot be used", function()
		local folder = support.temp_dir(support.on_cleanup)
		local function saved(name, adjusted, item)
			support.write(folder .. "/" .. name, dkjson.encode({ listings = { {
				item = item or "Rarity: Rare\nDoom Loop\nSapphire Ring", seller = "Someone",
				price = { amount = 1, currency = "divine" }, adjusted = adjusted,
				url = "https://www.pathofexile.com/trade2/search/poe2/Standard/abc",
			} } }))
			return folder .. "/" .. name
		end
		support.write(folder .. "/text", "Waiting 3 s")
		local cases = {
			{ folder .. "/none", 1, "result_unreadable" },
			{ folder .. "/text", 1, "invalid_result" },
			{ saved("one"), 2, "listing_not_found" },
			{ saved("wrong field", { quality = 20 }), 1, "invalid_result" },
			{ saved("no socket", { runes = { before = {}, after = { "Greater Body Rune" } } }), 1, "invalid_result" },
			{ saved("no anoint", { anoint = { "Pure Energy" } }), 1, "invalid_result" },
			{ saved("no base", nil, "Rarity: Rare\nDoom Loop\nStrange Hoop"), 1, "invalid_result" },
		}
		local results = run_cases(tablex.imap(function(case)
			return { { { slot = "Ring 2", empty = true },
				{ slot = "Ring 1", listing = { result = case[1], position = case[2] } } } }
		end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal(case[3], err.code, case[1])
			assert.is_truthy(err.message:find("changes[1].listing", 1, true), err.message)
		end
	end)
end)

describe("the request of pob-agent simulate", function()
	-- Each case has the second change of a request, or all of them, and a part of the message.
	local function assert_refused(cases)
		local results = run_cases(tablex.imap(function(case)
			return { case.changes or { { slot = "Ring 2", empty = true }, case[1] } }
		end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal("invalid_request", err.code, err.message)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
		end
	end

	it("is refused when a field is unknown, missing or wrong", function()
		assert_refused({
			{ changes = {}, [2] = "'changes' must have at least one change" },
			{ { slot = "Ring 1", itme = ring }, "unknown field 'changes[1].itme'" },
			{ { item = ring }, "missing field 'changes[1].slot'" },
			{ { slot = "Ring 1" }, "'changes[1]' changes nothing" },
			{ { slot = "Ring 1", item = 3 }, "'changes[1].item'" },
			{ { slot = "Ring 1", empty = false }, "'changes[1].empty' must be true" },
			{ { slot = "Ring 1", empty = true, item = ring }, "'changes[1].empty' goes only with 'slot'" },
			{ { slot = "Ring 1", item = ring, listing = { result = "x", position = 1 } }, "both 'item' and 'listing'" },
			{ { slot = "Ring 1", listing = { result = "x", position = 0 } }, "'changes[1].listing.position'" },
			{ { slot = "Helmet", quality = 1.5 }, "'changes[1].quality'" },
			{ { slot = "Helmet", addMods = {} }, "'changes[1]' changes nothing" },
			{ { slot = "Helmet", removeMods = {} }, "'changes[1]' changes nothing" },
			{ { slot = "Helmet", addMods = {}, removeMods = {} }, "'changes[1]' changes nothing" },
			{ { slot = "Helmet", removeMods = { "" } }, "'changes[1].removeMods[0]'" },
			{ { gem = "Elemental Weakness" }, "'changes[1]' changes nothing" },
			{ { gem = "Elemental Weakness", ["in"] = "Despair" }, "'changes[1]' changes nothing" },
			{ { gem = 3, level = 21 }, "'changes[1].gem'" },
			{ { level = 21 }, "missing field 'changes[1].gem'" },
			{ { gem = "Elemental Weakness", level = 0 }, "'changes[1].level'" },
			{ { gem = "Elemental Weakness", level = 1.5 }, "'changes[1].level'" },
			{ { gem = "Elemental Weakness", quality = -1 }, "'changes[1].quality'" },
			{ { gem = "Elemental Weakness", enabled = "no" }, "'changes[1].enabled'" },
			{ { gem = "Elemental Weakness", ["in"] = 3, level = 21 }, "'changes[1].in'" },
			{ { slot = "Helmet", gem = "Elemental Weakness", level = 21 }, "both 'slot' and 'gem'" },
			{ { slot = "Helmet", level = 21 }, "unknown field 'changes[1].level'" },
			{ { slot = "Helmet", ["in"] = "Despair" }, "unknown field 'changes[1].in'" },
			{ { gem = "Elemental Weakness", level = 21, item = ring }, "unknown field 'changes[1].item' for a gem change" },
		})
	end)

	it("is refused when the slot or the item is not one that PoB takes", function()
		assert_refused({
			{ { slot = "Hat", item = helmet }, "'changes[1].slot' 'Hat'" },
			{ { slot = "Hat", item = helmet }, "Helmet, Body Armour" },
			-- Not allocated in the tree.
			{ { slot = "Jewel 2491", item = jewel }, "'changes[1].slot' 'Jewel 2491'" },
			{ { slot = "Ring 1", item = "Rarity: Rare\nDoom Loop\nStrange Hoop" }, "'changes[1].item'" },
			{ { slot = "Ring 1", item = helmet }, "'changes[1].slot' 'Ring 1' does not take Doom Crown, Iron Crown" },
			{ changes = { { slot = "Ring 1", item = helmet }, { slot = "Ring 1", item = ring } },
				[2] = "'changes[0].slot' 'Ring 1' does not take" },
			{ { slot = "Ring 2", quality = 20 }, "'changes[1].slot' 'Ring 2' has no item to change" },
			{ { slot = "Ring 2", empty = true }, "'changes[1].slot' 'Ring 2' has no item to take out" },
		})
	end)

	it("is refused when another change takes out the item that it changes", function()
		local bow = "Rarity: Rare\nDoom Bow\nGemini Bow\nImplicits: 0"
		local socketed = ring:gsub("Implicits", "Sockets: J\nImplicits")
		local ruby = "Rarity: Rare\nDoom Eye\nRuby\nImplicits: 0\n10% increased maximum Life"
		local shield = { slot = "Weapon 2", quality = 20 }
		assert_refused({
			{ changes = { shield, { slot = "Weapon 1", item = bow } },
				[2] = "'changes[0].slot' 'Weapon 2' does not take Sunsplinter, Array Buckler" },
			{ changes = { { slot = "Weapon 1", item = bow }, shield }, [2] = "'changes[1].slot' 'Weapon 2' does not take" },
			{ changes = { { slot = "Ring 1", item = socketed }, { slot = "Ring 1 Jewel Socket 1", item = ruby },
				{ slot = "Ring 1", item = ring } }, [2] = "'changes[1].slot' 'Ring 1 Jewel Socket 1' does not take" },
		})
	end)

	it("is refused when the item cannot have the change", function()
		assert_refused({
			{ { slot = "Helmet", runes = { "Greater Body Rune", "Storm" } }, "unknown rune 'Storm' in 'changes[1].runes[1]'" },
			{ { slot = "Helmet", runes = { "Ancient Rune of Decay" } }, "'changes[1].runes[0]' does not fit" },
			{ { slot = "Helmet", runes = tablex.new(9, "Greater Body Rune") }, "'changes[1].runes' has more runes" },
			{ { slot = "Ring 1", runes = { "Greater Body Rune" } }, "changes[1].runes" },
			{ { slot = "Ring 1", quality = 20 }, "'changes[1].quality' does not go with Sorrow Twirl" },
			{ { slot = "Amulet", anoints = { "Pure Enemy" } }, "'Pure Enemy' in 'changes[1].anoints[0]'" },
			{ { slot = "Amulet", anoints = { "Pure Energy", "Beef" } }, "'changes[1].anoints' does not go with" },
			{ { slot = "Ring 1", anoints = { "Beef" } }, "it cannot be anointed" },
			{ { slot = "Ring 1", anoints = {} }, "'changes[1].anoints' does not go with Sorrow Twirl" },
			{ { slot = "Ring 1", runes = {} }, "'changes[1].runes' does not go with Sorrow Twirl" },
			{ { slot = "Ring 1", addMods = { "+5 to Splendid Nonsense" } }, "'changes[1].addMods[0]'" },
			{ { slot = "Ring 1", addMods = { "+5 to Strength", "Corrupted" } }, "'changes[1].addMods[1]'" },
			{ { slot = "Ring 1", addMods = { "+5 to Strength\nMirrored" } }, "'changes[1].addMods[0]'" },
			{ { slot = "Ring 1", removeMods = { "Strength" } }, "'changes[1].removeMods[0]' matches no mod" },
			{ { slot = "Ring 1", removeMods = { "Resistance" } }, "'changes[1].removeMods[0]' matches more than one mod" },
			-- One is of the rune.
			{ { slot = "Gloves", removeMods = { "Lightning Resistance" } }, "matches more than one mod" },
			{ { slot = "Helmet", removeMods = { "Lightning Resistance" } }, "matches only the line of a rune" },
		})
	end)

	it("is needed, and the usage lists the command", function()
		local usage = "pob-agent simulate <build> --request <file>"
		for _, args in ipairs({ { "simulate", support.fixture }, { "simulate" }, { "unknown" } }) do
			local result = support.run(args)
			assert.are.equal(2, result.code)
			local err = support.decode(result.stdout).error
			assert.are.equal("usage", err.code)
			assert.is_truthy(err.message:find(usage, 1, true), err.message)
		end
	end)

	it("comes from the standard input too", function()
		local request = support.read(request_file({ { slot = "Ring 1", empty = true } }))
		local result = support.run({ "simulate", support.fixture, "--request", "-" }, { stdin = request })
		assert.are.equal("Ring 1", trade_site.output_of(result).applied[1].slot)
	end)
end)
