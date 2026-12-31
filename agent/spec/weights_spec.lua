local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local changes_by_stat, output_of = trade_site.changes_by_stat, trade_site.output_of
local request_file = support.request_file

after_each(support.clean_up)

-- Runs `weights` once per case, `{ slot, fields = , build = }`, on the fixture unless it has a
-- `build`, and with a request only when it has `fields`.
local function run_cases(cases)
	return support.run_all(tablex.imap(function(case)
		local args = { "weights", case.build or support.fixture, case[1] }
		if case.fields then
			tablex.insertvalues(args, { "--request", request_file(case.fields) })
		end
		return { args }
	end, cases))
end

local function weights_all(cases)
	return tablex.imap(output_of, run_cases(cases))
end

local function weights(slot, fields, build)
	return weights_all({ { slot, fields = fields, build = build } })[1]
end

-- What `simulate` prints for each change of the item in the slot.
local function simulate_all(slot, changes, build)
	return tablex.imap(output_of, support.run_all(tablex.imap(function(change)
		local request = request_file({ changes = { tablex.merge({ slot = slot }, change, true) } })
		return { { "simulate", build or support.fixture, "--request", request } }
	end, changes)))
end

-- The gain in percent by the default weights, from what `simulate` prints. No skill of the fixture
-- is in Full DPS, so its damage is the main skill's.
local function default_gain(output)
	local changes = changes_by_stat(output)
	local function gain_of(stat)
		return changes[stat] and (changes[stat].after / changes[stat].before - 1) * 100 or 0
	end
	return (gain_of("TotalDPS") + 0.5 * gain_of("TotalEHP")) / 1.5
end

local function texts_of(entries)
	return tablex.imap(function(entry) return entry.text end, entries)
end

local function assert_ordered(entries, field)
	for index = 2, #entries do
		assert.is_true(entries[index - 1][field] >= entries[index][field], entries[index].text)
	end
end

describe("pob-agent weights", function()
	it("gives the loss of each mod of the equipped item, as `simulate` does without it", function()
		local output = weights("Ring 1")
		assert.are.same(tablex.makeset({ "build", "slot", "gains", "equipped" }), tablex.makeset(tablex.keys(output)))
		assert.are.same({ name = "gui-build" }, output.build)
		assert.are.equal("Ring 1", output.slot)
		assert.are.same(tablex.makeset({ "+25% to Cold Resistance", "31% increased Chaos Damage",
			"+133 to Evasion Rating", "+29 to maximum Life", "+32 to Intelligence", "+35% to Fire Resistance",
			"11.1 Life Regeneration per second" }), tablex.makeset(texts_of(output.equipped)))
		assert_ordered(output.equipped, "lossPercent")
		local simulated = simulate_all("Ring 1", tablex.imap(function(entry)
			return { removeMods = { entry.text } }
		end, output.equipped))
		for index, entry in ipairs(output.equipped) do
			support.assert_near(-default_gain(simulated[index]), entry.lossPercent, entry.text)
		end
		assert.is_true(output.equipped[1].lossPercent > 0)
	end)

	it("leaves the runes, the anoint and the enchantments of a corruption out of `equipped`", function()
		-- The wand has a rune and an enchantment, and the amulet has an anoint.
		local outputs = weights_all({ { "Weapon 1" }, { "Amulet" } })
		local expected = {
			{ "Grants Skill: Level 18 Shard of Winter", "26% more Spell Damage", "+147 to maximum Mana",
				"+4 to Level of all Cold Spell Skills", "+18 to Intelligence", "Gain 23 Life per enemy killed",
				"67% increased Mana Regeneration Rate" },
			{ "+12 to Spirit", "10% increased Rarity of Items found", "+4 to Level of all Fire Skills",
				"35% increased Mana Regeneration Rate", "Take 122 Fire Damage when you Ignite an Enemy" },
		}
		for index, output in ipairs(outputs) do
			local texts = texts_of(output.equipped)
			table.sort(texts)
			table.sort(expected[index])
			assert.are.same(expected[index], texts)
		end
	end)

	it("gives the gain of each mod that can roll on the base, as `simulate` does with it", function()
		local output = weights("Ring 1", { limit = 50 })
		assert_ordered(output.gains, "gainPercent")
		local simulated = simulate_all("Ring 1", tablex.imap(function(entry)
			return { addMods = { entry.text } }
		end, output.gains))
		local kinds = {}
		for index, entry in ipairs(output.gains) do
			assert.is_true(entry.gainPercent > 0, entry.text)
			support.assert_near(default_gain(simulated[index]), entry.gainPercent, entry.text)
			kinds[entry.kind] = true
		end
		assert.are.same({ explicit = true, corrupted = true }, kinds)
	end)

	it("measures the mods of a weapon, of armour and of a jewel", function()
		local jewel = support.build_file(support.with_jewel("61419", "Rarity: Rare\nDoom Eye\nTime-Lost Diamond\n"
			.. "Radius: Small\nImplicits: 0\nNotable Passive Skills in Radius also grant 2% increased maximum Life"))
		-- Not the default ones, which count the damage over time as well.
		local fields = { limit = 3, statWeights = { { stat = "TotalDPS", weightMult = 1 },
			{ stat = "TotalEHP", weightMult = 0.5 } } }
		local cases = {
			{ "Weapon 1", fields = fields }, { "Body Armour", fields = fields },
			{ "Jewel 61419", fields = fields, build = jewel },
		}
		for index, output in ipairs(weights_all(cases)) do
			local slot, build = cases[index][1], cases[index].build
			assert.are.equal(3, #output.gains, slot)
			assert.is_true(#output.equipped > 0, slot)
			local gain, loss = output.gains[1], output.equipped[1]
			local simulated = simulate_all(slot, { { addMods = { gain.text } }, { removeMods = { loss.text } } }, build)
			support.assert_near(default_gain(simulated[1]), gain.gainPercent, gain.text)
			support.assert_near(-default_gain(simulated[2]), loss.lossPercent, loss.text)
		end
	end)

	it("tells the affix, the origin and the level of the tier of each gain", function()
		local gains = support.by_id(weights("Ring 1", { limit = 50 }).gains)
		local life = gains["explicit.stat_3299347043"]
		assert.are.equal("prefix", life.affix)
		assert.are.equal("normal", life.origin)
		assert.are.equal(54, life.level)
		local spell_crit = gains["explicit.stat_737908626"]
		assert.are.equal("suffix", spell_crit.affix)
		assert.are.equal("normal", spell_crit.origin)
		assert.are.equal(81, spell_crit.level)
		local unveiled = gains["explicit.stat_3393628375"]
		assert.are.equal("suffix", unveiled.affix)
		assert.are.equal("desecrated", unveiled.origin)
		assert.are.equal(65, unveiled.level)
		-- A corruption has no affix.
		local corrupted = gains["enchant.stat_2923486259"]
		assert.are.equal("corrupted", corrupted.origin)
		assert.are.equal(1, corrupted.level)
		assert.is_nil(corrupted.affix)
	end)

	it("picks the easiest origin and level when more than one mod gives the same text", function()
		local exe = support.patched_pob("Data/ModVeiled.lua", function(text)
			local duplicates = table.concat({
				'["TestDuplicateLife"] = { type = "Prefix", "+(120-139) to maximum Life", level = 1,'
					.. ' weightKey = { "ring", "default" }, weightVal = { 1, 0 },'
					.. ' modTags = { "resource", "life" },'
					.. ' tradeHashes = { [3299347043] = { "+(120-139) to maximum Life" } } },',
				'["TestDuplicateColdChaos"] = { type = "Suffix",'
					.. ' "+(13-17)% to Cold and Chaos Resistances", level = 30,'
					.. ' weightKey = { "ring", "default" }, weightVal = { 1, 0 },'
					.. ' modTags = { "chaos_resistance", "cold_resistance", "elemental_resistance",'
					.. ' "unveiled_mod", "kurgal_mod", "elemental", "cold", "chaos", "resistance" },'
					.. ' tradeHashes = { [3393628375] = { "+(13-17)% to Cold and Chaos Resistances" } } },',
			}, "\n")
			return support.replace(text, "return {", "return {\n" .. duplicates)
		end)
		local result = support.run({ "weights", support.fixture, "Ring 1", "--request",
			request_file({ limit = 50 }) }, { exe = exe })
		local gains = support.by_id(output_of(result).gains)
		-- Normal comes before a desecrated mod of a lower level.
		local life = gains["explicit.stat_3299347043"]
		assert.are.equal("prefix", life.affix)
		assert.are.equal("normal", life.origin)
		assert.are.equal(54, life.level)
		-- Among the others, the lowest level wins.
		local cold_chaos = gains["explicit.stat_3393628375"]
		assert.are.equal("suffix", cold_chaos.affix)
		assert.are.equal("desecrated", cold_chaos.origin)
		assert.are.equal(30, cold_chaos.level)
	end)

	it("picks the easiest mod also when the same line has other tags and the same gain", function()
		local exe = support.patched_pob("Data/ModVeiled.lua", function(text)
			-- Their tags come first in alphabetical order.
			local harder = table.concat({
				'["TestTaggedLife"] = { type = "Prefix", "+(120-139) to maximum Life", level = 1,'
					.. ' weightKey = { "ring", "default" }, weightVal = { 1, 0 }, modTags = { "attack" },'
					.. ' tradeHashes = { [3299347043] = { "+(120-139) to maximum Life" } } },',
				'["TestTaggedColdChaos"] = { type = "Suffix",'
					.. ' "+(13-17)% to Cold and Chaos Resistances", level = 80,'
					.. ' weightKey = { "ring", "default" }, weightVal = { 1, 0 }, modTags = { "attack" },'
					.. ' tradeHashes = { [3393628375] = { "+(13-17)% to Cold and Chaos Resistances" } } },',
			}, "\n")
			return support.replace(text, "return {", "return {\n" .. harder)
		end)
		local result = support.run({ "weights", support.fixture, "Ring 1", "--request",
			request_file({ limit = 50 }) }, { exe = exe })
		local gains = support.by_id(output_of(result).gains)
		local life = gains["explicit.stat_3299347043"]
		assert.are.equal("{tags:resource,life}+139 to maximum Life", life.text)
		assert.are.equal("normal", life.origin)
		assert.are.equal(54, life.level)
		local cold_chaos = gains["explicit.stat_3393628375"]
		assert.is_nil(cold_chaos.text:find("{tags:attack}", 1, true))
		assert.are.equal("desecrated", cold_chaos.origin)
		assert.are.equal(65, cold_chaos.level)
	end)

	it("adds the best tier of each mod at its best roll, once by trade id", function()
		local output = weights("Ring 1", { limit = 50 })
		local gains = support.by_id(output.gains)
		-- The tiers of PoB's data for rings: (120-139) is the best of life, and (24-27)% of chaos resistance.
		assert.are.equal("{tags:resource,life}+139 to maximum Life", gains["explicit.stat_3299347043"].text)
		assert.are.equal("{tags:chaos_resistance,chaos,resistance}+27% to Chaos Resistance",
			gains["explicit.stat_2923486259"].text)
		-- Corruptions have tiers and an id of their own.
		assert.are.equal("{enchant}+19% to Chaos Resistance", gains["enchant.stat_2923486259"].text)
		assert.are.equal("corrupted", gains["enchant.stat_2923486259"].kind)
	end)

	it("counts the tags of a mod, so that one that completes an affinity shows that gain", function()
		-- As in the spec of `simulate`: the bonus for the fifth item with a life mod is 6% increased Life.
		local text = support.replace(support.with_jewel("61419", "Rarity: Unique\nPale Sovereign's Demand\n"
			.. "Diamond\nImplicits: 0\nGrants Greater Vitae Affinity\nCorrupted"),
			'<Slot itemId="18"', '<Slot itemId="0"')
		local ring = "Rarity: Rare\nDoom Loop\nSapphire Ring\nImplicits: 0\n+30% to Fire Resistance"
		local build = support.build_file(support.with_item("Ring 1", ring, text))
		local output = weights("Ring 1", { limit = 50, statWeights = { { stat = "Life", weightMult = 1 } } }, build)
		local life = support.by_id(output.gains)["explicit.stat_3299347043"]
		local simulated = simulate_all("Ring 1", { { addMods = { life.text } },
			{ addMods = { "+139 to maximum Life" } } }, build)
		local function gain_of(result)
			local change = changes_by_stat(result).Life
			return (change.after / change.before - 1) * 100
		end
		support.assert_near(gain_of(simulated[1]), life.gainPercent)
		assert.is_true(life.gainPercent > gain_of(simulated[2]) + 1)
	end)

	it("leaves out the mods that add nothing, and keeps those of the item that are worth nothing", function()
		local output = weights("Ring 1", { limit = 50, statWeights = { { stat = "Life", weightMult = 1 } } })
		for _, entry in ipairs(output.gains) do
			assert.is_true(entry.gainPercent > 0, entry.text)
			assert.is_nil(entry.text:find("to Evasion Rating", 1, true))
		end
		assert.are.equal(7, #output.equipped)
		assert.are.equal("+29 to maximum Life", output.equipped[1].text)
		assert.is_true(output.equipped[1].lossPercent > 0)
		for index = 2, 7 do
			assert.are.equal(0, output.equipped[index].lossPercent, output.equipped[index].text)
		end
	end)

	it("gives 20 gains unless the request has a limit, which leaves `equipped` whole", function()
		local outputs = weights_all({ { "Ring 1" }, { "Ring 1", fields = { limit = 2 } },
			{ "Ring 1", fields = { limit = 1000 } } })
		assert.are.equal(20, #outputs[1].gains)
		assert.are.same(tablex.sub(outputs[1].gains, 1, 2), outputs[2].gains)
		assert.are.same(outputs[1].equipped, outputs[2].equipped)
		-- There is no largest limit, so that a request can have them all.
		assert.is_true(#outputs[3].gains > 20)
		assert.are.same(outputs[1].gains, tablex.sub(outputs[3].gains, 1, 20))
	end)

	it("gives trade ids that `trade` takes in `requiredMods`", function()
		local gains = weights("Belt", { limit = 50 }).gains
		local function id_of(text)
			return gains[tablex.find_if(gains, function(entry)
				return entry.text:find(text, 1, true) ~= nil
			end)].tradeId
		end
		-- The site has the first one as a mod of its own among those of the same stat.
		local ids = { id_of("Legacy of Diamond"), id_of("}+179 to maximum Life"), id_of("{enchant}+40 to maximum Life") }
		local request = request_file({ slot = "Belt", requiredMods = tablex.imap(function(id)
			return { tradeId = id }
		end, ids) })
		local output = output_of(support.run({ "trade", support.fixture, "--request", request, "--query-only" }))
		local required = tablex.filter(output.query.stats, function(group) return group.type == "and" end)[1]
		assert.are.same(ids, tablex.imap(function(filter) return filter.id end, required.filters))
	end)

	it("keeps a mod of the item that PoB does not understand, as one that is worth nothing", function()
		local ring = "Rarity: Rare\nDoom Loop\nSapphire Ring\nImplicits: 0\n+30% to Fire Resistance\n+5 to Splendid Nonsense"
		local output = weights("Ring 1", nil, support.build_file(support.with_item("Ring 1", ring)))
		assert.are.same({ text = "+5 to Splendid Nonsense", lossPercent = 0 }, output.equipped[2])
	end)

	it("counts Runic Ward only when the request includes it, and then as `simulate` does", function()
		local ward = "+35 to maximum Runic Ward"
		local ring = "Rarity: Rare\nDoom Loop\nSapphire Ring\nImplicits: 0\n+30% to Fire Resistance\n" .. ward
		local build = support.build_file(support.with_item("Ring 1", ring))
		local ward_weight = { { stat = "Ward", weightMult = 1 } }
		local losses = tablex.imap(function(output)
			return output.equipped[tablex.find(texts_of(output.equipped), ward)].lossPercent
		end, weights_all({
			{ "Ring 1", build = build },
			{ "Ring 1", build = build, fields = { includeRunicWard = true } },
			{ "Ring 1", build = build, fields = { includeRunicWard = true, statWeights = ward_weight } },
		}))
		local simulated = simulate_all("Ring 1", { { removeMods = { ward } } }, build)[1]
		assert.are.equal(0, losses[1])
		assert.is_true(losses[2] > 0)
		support.assert_near(-default_gain(simulated), losses[2])
		-- The ring has all the Runic Ward of the build.
		support.assert_near(100, losses[3])
	end)

	it("refuses a slot that is empty or unknown and a request that is wrong", function()
		local empty = support.build_file(support.replace(support.fixture_xml, '<Slot itemId="18"', '<Slot itemId="0"'))
		local cases = {
			{ { "Ring 2", build = empty }, "'slot' 'Ring 2' has no item" },
			{ { "Hat" }, "unknown 'slot' 'Hat'" },
			{ { "Hat" }, "slots: Weapon 1, Weapon 2, Helmet," },
			{ { "Ring 1", fields = '{"limit": 0}' }, "limit" },
			{ { "Ring 1", fields = '{"statWeights": [{"stat": "Spam", "weightMult": 1}]}' }, "Spam" },
			{ { "Ring 1", fields = '{"slot": "Ring 1"}' }, "slot" },
			{ { "Ring 1", fields = '{"includeRunicWard": 1}' }, "'includeRunicWard' must be true or false" },
			-- Without Runic Ward, every mod would be worth nothing by this weight.
			{ { "Ring 1", fields = '{"statWeights": [{"stat": "Life", "weightMult": 1}, {"stat": "Ward", "weightMult": 1}]}' },
				"'statWeights[1].stat' is 'Ward', which needs 'includeRunicWard': true" },
		}
		local results = run_cases(tablex.imap(function(case) return case[1] end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal("invalid_request", err.code, err.message)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
		end
	end)

	it("reads the request from standard input and lists the command in usage", function()
		local result = support.run({ "weights", support.fixture, "Ring 1", "--request", "-" }, { stdin = '{"limit": 1}' })
		assert.are.equal(1, #output_of(result).gains)
		for _, args in ipairs({ { "weights" }, { "weights", support.fixture }, { "unknown" } }) do
			local failed = support.run(args)
			assert.are.equal(2, failed.code)
			local err = support.decode(failed.stdout).error
			assert.are.equal("usage", err.code)
			assert.is_truthy(err.message:find("pob-agent weights <build> <slot> [--request <file>]", 1, true), err.message)
		end
	end)
end)
