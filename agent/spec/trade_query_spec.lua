local support = require("support")
local tablex = require("pl.tablex")
local decode = support.decode

-- Runs `trade --query-only` once per case: the request, as JSON text, and the build
-- (the fixture by default). Returns the results in the same order.
local function run_all(cases)
	local dir = support.temp_dir(finally)
	local runs = {}
	for index, case in ipairs(cases) do
		local request, build = dir .. "/" .. index .. ".json", dir .. "/" .. index .. ".xml"
		support.write(request, case[1])
		support.write(build, case[2] or support.fixture_xml)
		runs[index] = { { "trade", build, "--request", request, "--query-only" } }
	end
	return support.run_all(runs)
end

-- The outputs of cases that must succeed, without the name of the build. Several
-- tests look at the same case, so each one runs only once.
local output_of_case = {}
local function generate_all(cases)
	local function key(case)
		return case[1] .. (case[2] or "")
	end
	local pending = tablex.filter(cases, function(case)
		return output_of_case[key(case)] == nil
	end)
	for index, result in ipairs(run_all(pending)) do
		assert.are.equal(0, result.code, pending[index][1] .. ": " .. result.stdout .. result.stderr)
		local output = decode(result.stdout)
		output.build = nil
		output_of_case[key(pending[index])] = output
	end
	return tablex.imap(function(case)
		return output_of_case[key(case)]
	end, cases)
end

local function generate(request, build_xml)
	return generate_all({ { request, build_xml } })[1]
end

local function by_id(mods)
	local found = {}
	for _, mod in ipairs(mods) do
		assert.is_nil(found[mod.tradeId], "listed twice: " .. mod.tradeId)
		found[mod.tradeId] = mod
	end
	return found
end

describe("pob-agent trade --query-only", function()
	it("prints the query and its weighted mods, ordered by contribution", function()
		local output = generate('{"slot": "Ring 1"}')
		assert.are.equal("Ring 1", output.slot)
		assert.are.same({
			category = { option = "accessory.ring" },
			rarity = { option = "nonunique" },
		}, output.query.filters.type_filters.filters)
		assert.are.same({ option = "securable" }, output.query.status)

		local weights = output.query.stats[1]
		assert.are.equal("weight", weights.type)
		assert.is_true(#output.mods > 10)
		assert.are.equal(#weights.filters, #output.mods)
		for index, mod in ipairs(output.mods) do
			assert.are.equal(weights.filters[index].id, mod.tradeId)
			assert.are.equal(weights.filters[index].value.weight, mod.weight)
			assert.is_true(index == 1 or mod.contribution <= output.mods[index - 1].contribution)
		end
		assert.are.equal("# to maximum Life", by_id(output.mods)["explicit.stat_3299347043"].text)
	end)

	it("weighs Full DPS and Total EHP by default, from the main skill when no skill is in Full DPS", function()
		local output, explicit_weights, with_full_dps = unpack(generate_all({
			{ '{"slot": "Ring 1"}' },
			{ [[{"slot": "Ring 1", "statWeights": [
				{"stat": "FullDPS", "weightMult": 1}, {"stat": "TotalEHP", "weightMult": 0.5}]}]] },
			{ '{"slot": "Ring 1"}', support.with_full_dps() },
		}))
		assert.are.same({
			{ stat = "FullDPS", weightMult = 1 },
			{ stat = "TotalEHP", weightMult = 0.5 },
		}, output.statWeights)
		assert.are.equal("mainSkill", output.fullDpsSource)
		assert.are.same(output, explicit_weights)
		assert.are.equal("fullDps", with_full_dps.fullDpsSource)
	end)

	it("gives other weights for other stats", function()
		local default, only_life = unpack(generate_all({
			{ '{"slot": "Ring 1"}' },
			{ '{"slot": "Ring 1", "statWeights": [{"stat": "Life", "weightMult": 1}]}' },
		}))
		local damage, life = by_id(default.mods), by_id(only_life.mods)
		assert.is_nil(only_life.fullDpsSource)
		assert.is_nil(life["explicit.stat_2974417149"])
		assert.is_not_nil(damage["explicit.stat_2974417149"])
		assert.are_not.equal(damage["explicit.stat_3299347043"].weight, life["explicit.stat_3299347043"].weight)
	end)

	it("reads the request from standard input", function()
		local result = support.run({ "trade", support.fixture, "--request", "-", "--query-only" },
			{ stdin = '{"slot": "Ring 1"}' })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("gui-build", output.build.name)
		output.build = nil
		assert.are.same(generate('{"slot": "Ring 1"}'), output)
	end)

	it("puts the filters of the request in the query", function()
		local full, short = unpack(generate_all({
			{ [[{"slot": "Helmet", "maxPrice": 5, "maxPriceType": "divine", "maxLevel": 70,
			"sockets": 1, "includeMirrored": true,
			"requiredMods": [{"tradeId": "explicit.stat_3299347043", "value": 50}],
			"blockedMods": [{"tradeId": "explicit.stat_4080418644"}]}]] },
			{ '{"slot": "Helmet", "includeMirrored": false, "maxPrice": 5}' },
		}))
		local query = full.query
		assert.are.same({ option = "divine", max = 5 }, query.filters.trade_filters.filters.price)
		assert.are.same({ max = 70 }, query.filters.req_filters.filters.lvl)
		assert.are.same({ min = 1 }, query.filters.equipment_filters.filters.rune_sockets)
		assert.is_nil(query.filters.misc_filters)
		assert.are.same({ type = "and", filters = { { id = "explicit.stat_3299347043", value = { min = 50 } } } },
			query.stats[2])
		assert.are.same({ type = "not", filters = { { id = "explicit.stat_4080418644" } } }, query.stats[3])

		query = short.query
		assert.is_false(query.filters.misc_filters.filters.mirrored)
		assert.are.same({ max = 5 }, query.filters.trade_filters.filters.price)
	end)

	it("weighs corrupted mods and runes when the request asks for them", function()
		local function kinds(output)
			local found = {}
			for _, mod in ipairs(output.mods) do
				found[mod.tradeId:match("^%a+")] = true
			end
			return found
		end
		-- PoB's own table has no rune for gloves.
		local gloves, runes, wand, corrupted = unpack(generate_all({
			{ '{"slot": "Gloves"}' },
			{ '{"slot": "Gloves", "includeRunes": true}' },
			{ '{"slot": "Weapon 1"}' },
			{ '{"slot": "Weapon 1", "includeCorrupted": true}' },
		}))
		assert.is_nil(kinds(gloves).rune)
		assert.is_true(kinds(runes).rune)
		assert.is_nil(kinds(wand).enchant)
		assert.is_true(kinds(corrupted).enchant)
	end)

	it("generates a query for every other equipment slot, also when it is empty", function()
		local empty = support.replace(support.fixture_xml, 'itemId="5" itemPbURL="" name="Helmet"',
			'itemId="0" itemPbURL="" name="Helmet"')
		local categories = { "weapon.wand", "armour.chest", "armour.boots", "accessory.amulet", "accessory.ring",
			"armour.helmet" }
		local outputs = generate_all({
			{ '{"slot": "Weapon 1"}' },
			{ '{"slot": "Body Armour"}' },
			{ '{"slot": "Boots"}' },
			{ '{"slot": "Amulet"}' },
			{ '{"slot": "Ring 2"}' },
			{ '{"slot": "Helmet"}', empty },
		})
		for index, category in ipairs(categories) do
			assert.are.equal(category, outputs[index].query.filters.type_filters.filters.category.option)
			assert.is_true(#outputs[index].mods > 0, category)
		end
	end)

	-- The build gains guard from what each flask recovers, so its mods have a value.
	it("generates a query for flasks, and says so when no mod improves the build", function()
		local cases = {
			{
				slot = "Flask 1", item = 13, category = "flask.life", mod = "explicit.stat_1261982764",
				guard = "life flasks applied to you grant guard for 4 seconds equal to 50% of the life recovery "
					.. "they apply",
			},
			{
				slot = "Flask 2", item = 16, category = "flask.mana", mod = "explicit.stat_1811130680",
				guard = "using a mana flask grants guard equal to 50% of flask's recovery amount for 4 seconds",
			},
		}
		local runs = { { '{"slot": "Flask 1"}' } }
		for _, case in ipairs(cases) do
			local slot = 'itemId="' .. case.item .. '" itemPbURL="" name="' .. case.slot .. '"'
			local build = support.replace(support.with_custom_mod(case.guard), slot, 'active="true" ' .. slot)
			runs[#runs + 1] = { '{"slot": "' .. case.slot .. '"}', build }
		end
		local results = run_all(runs)
		for index, case in ipairs(cases) do
			local result = results[index + 1]
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
			local output = decode(result.stdout)
			assert.are.equal(case.category, output.query.filters.type_filters.filters.category.option)
			assert.is_not_nil(by_id(output.mods)[case.mod], case.slot)
		end

		assert.are.equal(1, results[1].code, results[1].stdout)
		local error_output = decode(results[1].stdout).error
		assert.are.equal("no_weighted_mods", error_output.code)
		assert.is_truthy(error_output.message:find("'Flask 1'", 1, true), error_output.message)
	end)

	-- PoB's own table has only runes for shields.
	it("weighs the explicit mods of every type of shield", function()
		local bases = {
			{ "Array Buckler", "armour.buckler" },
			{ "Pelage Targe", "armour.focus" },
			{ "Omen Crest Shield", "armour.crestshield" },
			{ "Glacial Fortress", "armour.towershield" },
		}
		local cases = {}
		for index, entry in ipairs(bases) do
			cases[index] = { '{"slot": "Weapon 2"}', support.replace(support.fixture_xml, "Array Buckler", entry[1]) }
		end
		for index, output in ipairs(generate_all(cases)) do
			local base, category = unpack(bases[index])
			assert.are.equal(category, output.query.filters.type_filters.filters.category.option)
			local mods = by_id(output.mods)
			assert.is_true(mods["explicit.stat_2481353198"].weight > 0, base)
			-- Life rolls from 10 to 199 on a shield, so PoB tries it at 105.
			local life = mods["explicit.stat_3299347043"]
			assert.is_true(math.abs(life.contribution / life.weight - 105) < 1e-6, base)
		end
	end)

	it("weighs explicit mods of a quarterstaff that PoB's table does not list for it", function()
		local build = support.replace(support.fixture_xml, "Frigid Wand", "Warding Quarterstaff")
		build = support.replace(build, 'itemId="1" itemPbURL="" name="Weapon 2"',
			'itemId="0" itemPbURL="" name="Weapon 2"')
		local output = generate('{"slot": "Weapon 1"}', build)
		assert.are.equal("weapon.warstaff", output.query.filters.type_filters.filters.category.option)
		local mods = by_id(output.mods)
		-- Lightning Damage and Intelligence; the one after them is in PoB's table.
		assert.is_true(mods["explicit.stat_2231156303"].weight > 0)
		assert.is_true(mods["explicit.stat_328541901"].weight > 0)
		assert.is_true(mods["explicit.stat_3278136794"].weight > 0)
	end)

	-- The expected weights are those of PoB's generator alone, with its own table.
	it("keeps the weights of the mods PoB already lists for the slot", function()
		local expected = {
			{
				["explicit.stat_124131830"] = 150.2008848,
				["explicit.stat_2974417149"] = 2.269418342,
				["implicit.stat_2915988346"] = 3.437651069,
				["implicit.stat_3372524247"] = 1.842667124,
				["explicit.stat_3372524247"] = 1.771795311,
				["explicit.stat_3299347043"] = 0.1100261818,
			},
			{
				["explicit.stat_264262054|4"] = 172.2118624,
				["explicit.stat_1671376347"] = 1.812423687,
				["explicit.stat_3299347043"] = 0.1115055884,
				["explicit.stat_4080418644"] = 0.2236623775,
				["explicit.stat_809229260"] = 0.017989317,
			},
		}
		local outputs = generate_all({ { '{"slot": "Ring 1"}' }, { '{"slot": "Belt"}' } })
		for index, weights in ipairs(expected) do
			local slot, mods = outputs[index].slot, by_id(outputs[index].mods)
			for id, weight in pairs(weights) do
				assert.is_true(math.abs(mods[id].weight / weight - 1) < 1e-8, slot .. ": " .. id)
			end
			-- An implicit PoB lacks, because its base has a "Grants Skill" line.
			assert.are.equal(slot == "Belt", mods["implicit.stat_4080418644"] ~= nil)
		end
	end)
end)

describe("pob-agent trade request errors", function()
	-- Each case is a request and a part of the message that refuses it.
	local function assert_refused(cases)
		for index, result in ipairs(run_all(tablex.imap(function(case)
			return { case[1] }
		end, cases))) do
			local request, expected = unpack(cases[index])
			assert.are.equal(1, result.code, request .. ": " .. result.stdout)
			local error_output = decode(result.stdout).error
			assert.are.equal("invalid_request", error_output.code, request)
			assert.is_truthy(error_output.message:find(expected, 1, true), request .. ": " .. error_output.message)
		end
	end

	it("names the field that is unknown, missing or has a wrong value", function()
		assert_refused({
			{ '{"slot": "Ring 1", "color": 1}', "unknown field 'color'" },
			{ '{"slot": "Ring 1", "minWard": 1}', "unknown field 'minWard'" },
			{ '{}', "missing field 'slot'" },
			{ '{"slot": 1}', "'slot' must be a text" },
			{ '{"slot": null}', "'slot' must be a text" },
			{ '{"slot": "Ring 1", "maxPrice": "5"}', "'maxPrice' must be a number above 0" },
			{ '{"slot": "Ring 1", "maxPrice": null}', "'maxPrice' must be a number above 0" },
			{ '{"slot": "Ring 1", "maxPrice": 0}', "'maxPrice' must be a number above 0" },
			{ '{"slot": "Ring 1", "maxPrice": 1e999}', "'maxPrice' must be a number above 0" },
			{ '{"slot": "Ring 1", "maxPrice": 5, "maxPriceType": "gold"}', "'maxPriceType' must be one of: exalted" },
			{ '{"slot": "Ring 1", "maxPriceType": "divine"}', "'maxPriceType' needs 'maxPrice'" },
			{ '{"slot": "Ring 1", "maxLevel": 101}', "'maxLevel' must be a whole number from 1 to 100" },
			{ '{"slot": "Ring 1", "sockets": 1.5}', "'sockets' must be a whole number" },
			{ '{"slot": "Ring 1", "includeMirrored": "yes"}', "'includeMirrored' must be true or false" },
			{ '{"slot": "Ring 1", "includeCorrupted": 1}', "'includeCorrupted' must be true or false" },
			{ '{"slot": "Ring 1", "includeRunes": 1}', "'includeRunes' must be true or false" },
			{ '{"slot": "Ring 1", "limit": 0}', "'limit' must be a whole number from 1 to 50" },
			{ '{"slot": "Ring 1", "limit": 51}', "'limit' must be a whole number from 1 to 50" },
			{ '{"slot": "Ring 1", "constraints": "none"}', "'constraints' must be one of: strict, cap, aggregate" },
			{ '{"slot": "Ring 1", "league": ""}', "'league' must be a text" },
			{ '{"slot": "Ring 1", "statWeights": {}}', "'statWeights' must be a list" },
			{ '{"slot": "Ring 1", "statWeights": []}', "'statWeights' must have at least one stat" },
			{ '{"slot": "Ring 1", "statWeights": ["Life"]}', "'statWeights[0]' must be an object" },
			{ '{"slot": "Ring 1", "statWeights": [{"stat": "Life"}]}', "missing field 'statWeights[0].weightMult'" },
			{ '{"slot": "Ring 1", "statWeights": [{"stat": "Life", "weightMult": "1"}]}',
				"'statWeights[0].weightMult' must be a number above 0" },
			{ '{"slot": "Ring 1", "requiredMods": "life"}', "'requiredMods' must be a list" },
			{ '{"slot": "Ring 1", "requiredMods": [{"value": 1}]}', "missing field 'requiredMods[0].tradeId'" },
			{ '{"slot": "Ring 1", "blockedMods": [{"tradeId": "a"}, {"tradeId": "b", "min": 1}]}',
				"unknown field 'blockedMods[1].min'" },
			{ '{"slot": "Ring 1", "jewelType": "Base"}', "'jewelType' is not supported yet" },
			{ '{"slot": "Ring 1", "special": {"itemName": "Megalomaniac"}}', "'special' is not supported yet" },
			{ '{"slot": "Ring 1"', "not valid JSON" },
			{ '{"slot": "Ring 1"} {}', "not valid JSON" },
			{ '', "not valid JSON" },
			{ '["Ring 1"]', "must be a JSON object" },
			{ '"Ring 1"', "must be a JSON object" },
		})
	end)

	it("names the stat or the trade id PoB does not know", function()
		assert_refused({
			{ '{"slot": "Ring 1", "statWeights": [{"stat": "Luck", "weightMult": 1}]}',
				"unknown stat 'Luck' in 'statWeights[0].stat'; stats: FullDPS, " },
			{ '{"slot": "Ring 1", "blockedMods": [{"tradeId": "explicit.stat_1"}]}',
				"unknown trade id 'explicit.stat_1' in 'blockedMods[0].tradeId'" },
		})
	end)

	it("lists the valid slots for a slot that is unknown or not supported", function()
		assert_refused(tablex.imap(function(slot)
			return { '{"slot": "' .. slot .. '"}', "'slot' '" .. slot .. "'; slots: Weapon 1, Weapon 2, Helmet, "
				.. "Body Armour, Gloves, Boots, Amulet, Ring 1, Ring 2, Belt, Flask 1, Flask 2" }
		end, { "Hat", "Charm 1", "Jewel 61419", "Weapon 1 Swap" }))
	end)

	it("says when the required mods leave no room for the weighted ones", function()
		local mod = '{"tradeId": "explicit.stat_3299347043"}'
		assert_refused({ { '{"slot": "Ring 1", "requiredMods": [' .. mod .. (", " .. mod):rep(33) .. "]}",
			"leave no room in the query" } })
	end)
end)

describe("pob-agent trade errors", function()
	it("exits 1 when the request or the build cannot be read", function()
		local cases = {
			{ { "trade", support.fixture, "--request", "/nonexistent.json", "--query-only" }, "request_unreadable" },
			{ { "trade", "/nonexistent.xml", "--request", "-", "--query-only" }, "file_not_found" },
		}
		for _, case in ipairs(cases) do
			local result = support.run(case[1], { stdin = '{"slot": "Ring 1"}' })
			assert.are.equal(1, result.code, result.stdout)
			assert.are.equal(case[2], decode(result.stdout).error.code)
		end
	end)

	it("says that the search is not available yet without --query-only", function()
		local result = support.run({ "trade", support.fixture, "--request", "-" }, { stdin = '{"slot": "Ring 1"}' })
		assert.are.equal(1, result.code, result.stdout)
		local error_output = decode(result.stdout).error
		assert.are.equal("search_unavailable", error_output.code)
		assert.is_truthy(error_output.message:find("not available yet", 1, true), error_output.message)
	end)

	it("exits 2 on wrong usage", function()
		local cases = {
			{ { "trade" }, "missing build" },
			{ { "trade", "a.xml" }, "'--request'" },
			{ { "trade", "a.xml", "--request" }, "'--request' requires an argument" },
			{ { "trade", "-", "--request", "-" }, "unknown option '-'" },
			{ { "trade", "a.xml", "b.xml", "--request", "-" }, "unexpected argument 'b.xml'" },
		}
		for _, case in ipairs(cases) do
			local result = support.run(case[1])
			assert.are.equal(2, result.code, case[2])
			local message = decode(result.stdout).error.message
			assert.is_truthy(message:find(case[2], 1, true), message)
			assert.is_truthy(message:find("pob-agent trade <build> --request <file>", 1, true), message)
		end
	end)

	-- PoB drops an error raised while it weighs the mods and goes on with those it
	-- already has. This one is raised after the explicit mods have their weights.
	it("reports an error inside PoB's generation instead of a partial query", function()
		local dir = support.temp_dir(finally)
		local exe = support.fake_root(dir)
		assert(support.mkdir(dir .. "/pob"))
		support.shell("cp", "-rsH", support.root .. "/pob/src", support.root .. "/pob/runtime", dir .. "/pob")
		local target = dir .. "/pob/src/Classes/TradeQueryGenerator.lua"
		local text = support.read(target)
		assert(os.remove(target))
		local weigh_implicits = 'self:GenerateModWeights(self.modData["Implicit"])'
		support.write(target, support.replace(text, weigh_implicits, 'error("broken weights")'))

		local result = support.run({ "trade", support.fixture, "--request", "-", "--query-only" },
			{ exe = exe, stdin = '{"slot": "Ring 1"}' })
		assert.are.equal(1, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.is_nil(output.query)
		assert.are.equal("query_failed", output.error.code)
		assert.is_truthy(output.error.message:find("broken weights", 1, true), output.error.message)
	end)
end)
