local support = require("support")
local tablex = require("pl.tablex")
local decode = support.decode

after_each(support.clean_up)

-- Runs `trade --query-only` once per case: the request, as JSON text, and the build
-- (the fixture by default). Returns the results in the same order. `exe` is another
-- executable to run.
local function run_all(cases, exe)
	local dir = support.temp_dir(finally)
	local runs = {}
	for index, case in ipairs(cases) do
		local request, build = dir .. "/" .. index .. ".json", dir .. "/" .. index .. ".xml"
		support.write(request, case[1])
		support.write(build, case[2] or support.fixture_xml)
		runs[index] = { { "trade", build, "--request", request, "--query-only" }, { exe = exe } }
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

local by_id = support.by_id

-- The fixture as PoB saves it from another view.
local function saved_in(view)
	return support.replace(support.fixture_xml, 'viewMode="ITEMS"', 'viewMode="' .. view .. '"')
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
		assert.are.equal("#% increased Spell Damage", by_id(output.mods)["explicit.stat_2974417149"].text)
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
			{ '{"slot": "Ring 1", "includeCorrupted": false}' },
			{ '{"slot": "Ring 1", "includeCorrupted": false, "statWeights": [{"stat": "Life", "weightMult": 1}]}' },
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

	it("searches corrupted and mirrored items unless the request leaves them out", function()
		local default, explicit, no_corrupted, neither = unpack(generate_all({
			{ '{"slot": "Weapon 1"}' },
			{ '{"slot": "Weapon 1", "includeCorrupted": true, "includeMirrored": true}' },
			{ '{"slot": "Weapon 1", "includeCorrupted": false}' },
			{ '{"slot": "Weapon 1", "includeCorrupted": false, "includeMirrored": false}' },
		}))
		assert.are.same(explicit, default)
		assert.is_nil(default.query.filters.misc_filters)
		assert.are.same({ corrupted = { option = "false" } }, no_corrupted.query.filters.misc_filters.filters)
		assert.are.same({ corrupted = { option = "false" }, mirrored = false },
			neither.query.filters.misc_filters.filters)
	end)

	it("weighs runes when the request asks for them, and corrupted mods unless it does not want them", function()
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
			{ '{"slot": "Weapon 1", "includeCorrupted": false}' },
			{ '{"slot": "Weapon 1"}' },
		}))
		assert.is_nil(kinds(gloves).rune)
		assert.is_true(kinds(runes).rune)
		assert.is_nil(kinds(wand).enchant)
		assert.is_true(kinds(corrupted).enchant)
	end)

	-- The mods of an output about Runic Ward, and the others.
	local function split_runic_ward(output)
		local ward, others = {}, {}
		for _, mod in ipairs(output.mods) do
			table.insert(mod.text:find("Runic Ward", 1, true) and ward or others, mod)
		end
		return ward, others
	end

	it("gives the room of the Runic Ward mods to the next ones unless the request includes them", function()
		local cases = {
			{ slot = "Amulet", ward = { "implicit.stat_3336230913" } },
			{ slot = "Body Armour", ward = { "rune.stat_774059442", "rune.stat_386720106" } },
		}
		local requests = {}
		for _, case in ipairs(cases) do
			local request = '{"slot": "' .. case.slot .. '", "includeRunes": true'
			tablex.insertvalues(requests, {
				{ request .. "}" },
				{ request .. ', "includeRunicWard": false}' },
				{ request .. ', "includeRunicWard": true}' },
			})
		end
		local outputs = generate_all(requests)
		for index, case in ipairs(cases) do
			local default, without, with = unpack(outputs, index * 3 - 2, index * 3)
			assert.are.same(without, default)
			assert.are.same({}, (split_runic_ward(default)))

			local ward, others = split_runic_ward(with)
			assert.are.equal(#case.ward, #ward, case.slot)
			for _, id in ipairs(case.ward) do
				assert.is_not_nil(by_id(ward)[id], id)
			end
			-- Both queries are full, and the other mods keep their weights. Those that
			-- contribute exactly the same may change places.
			assert.are.equal(#with.mods, #default.mods, case.slot)
			local kept = by_id(default.mods)
			for _, mod in ipairs(others) do
				assert.are.same(mod, kept[mod.tradeId])
			end
		end
	end)

	-- PoB's table has explicit Runic Ward mods with no category and no corrupted one, so
	-- this gives the amulet one of each. The site has no id for a corrupted one either:
	-- that of the crafted mod stands in for it.
	it("leaves out the explicit and corrupted Runic Ward mods too", function()
		local range = '["Amulet"] = { ["min"] = 30, ["max"] = 40 }, '
		local exe = support.patched_pob("Data/QueryMods.lua", function(text)
			text = support.replace(text, '["Corrupted"] = {', '["Corrupted"] = { ["3336230913"] = { ' .. range
				.. '["specialCaseData"] = {}, ["usePositiveSign"] = true, ["tradeMod"] = { ["type"] = "crafted", '
				.. '["id"] = "crafted.stat_3336230913", ["text"] = "# to maximum Runic Ward" } },')
			local explicit = text:find('["Explicit"] = {', 1, true)
			local key = '["3336230913"] = {'
			return text:sub(1, explicit - 1) .. support.replace(text:sub(explicit), key, key .. " " .. range)
		end)
		local with, default = unpack(tablex.imap(function(result)
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
			return decode(result.stdout)
		end, run_all({ { '{"slot": "Amulet", "includeRunicWard": true}' }, { '{"slot": "Amulet"}' } }, exe)))
		local weighed = by_id(with.mods)
		for _, kind in ipairs({ "explicit", "implicit", "crafted" }) do
			assert.is_not_nil(weighed[kind .. ".stat_3336230913"], kind)
		end
		assert.are.same({}, (split_runic_ward(default)))
	end)

	it("keeps the Runic Ward mods the request requires or blocks", function()
		local request = [[{"slot": "Amulet", "includeRunicWard": %s,
			"requiredMods": [{"tradeId": "implicit.stat_3336230913", "value": 35}],
			"blockedMods": [{"tradeId": "implicit.stat_4273473110"}]}]]
		for _, output in ipairs(generate_all({ { request:format("false") }, { request:format("true") } })) do
			assert.are.same({ { id = "implicit.stat_3336230913", value = { min = 35 } } }, output.query.stats[2].filters)
			assert.are.same({ { id = "implicit.stat_4273473110" } }, output.query.stats[3].filters)
		end
	end)

	it("says that Runic Ward is not weighed when only its mods improve the build", function()
		local ward = '{"slot": "Amulet", "statWeights": [{"stat": "Ward", "weightMult": 1}]'
		local result, weighed = unpack(run_all({ { ward .. "}" }, { ward .. ', "includeRunicWard": true}' } }))
		assert.are.equal(1, result.code, result.stdout)
		local error_output = decode(result.stdout).error
		assert.are.equal("no_weighted_mods", error_output.code)
		assert.is_truthy(error_output.message:find("'includeRunicWard'", 1, true), error_output.message)
		assert.are.equal(0, weighed.code, weighed.stdout .. weighed.stderr)
	end)

	-- PoB asks for half of the score of the current item. With its Runic Ward in the
	-- score and out of the weights, no listing would reach it.
	it("does not count the current item's Runic Ward in the minimum when it is not weighed", function()
		local amulet_line = "Take 102 Fire Damage when you Ignite an Enemy"
		local with_ward = support.replace(support.fixture_xml, amulet_line,
			amulet_line .. "\n+35 to maximum Runic Ward")
		local request = '{"slot": "Amulet", "statWeights": [{"stat": "Ward", "weightMult": 1}, '
			.. '{"stat": "Life", "weightMult": 1}]'
		local plain, without, with = unpack(generate_all({
			{ request .. "}" },
			{ request .. "}", with_ward },
			{ request .. ', "includeRunicWard": true}', with_ward },
		}))
		local function minimum(output)
			return output.query.stats[1].value.min
		end
		assert.is_true(math.abs(minimum(without) - minimum(plain)) < 1e-6)
		assert.is_true(minimum(with) > minimum(without) + 1)
	end)

	-- PoB asks for half of the score of the current item, and so for nothing in an empty slot.
	it("starts from what the two best mods add up to, or from PoB's own minimum when it is higher", function()
		local jewelled = support.with_jewel("61419",
			"Rarity: Rare\nDoom Eye\nEmerald\nImplicits: 0\n+500 to maximum Life")
		local damage = '{"slot": "Jewel 61419", "statWeights": [{"stat": "FullDPS", "weightMult": %d}], %s}'
		local life = '{"slot": "Jewel 61419", "jewelType": "Base", "statWeights": [{"stat": "Life", "weightMult": 1}]}'
		local base, scaled, radius, special, empty, filled = unpack(tablex.imap(function(output)
			return { minimum = output.query.stats[1].value.min,
				best = output.mods[1].contribution + output.mods[2].contribution }
		end, generate_all({
			{ damage:format(1, '"jewelType": "Base"') },
			{ damage:format(10, '"jewelType": "Base"') },
			{ damage:format(1, '"jewelType": "Radius"') },
			{ damage:format(1, '"special": {"itemName": "Heart of the Well"}') },
			{ life },
			{ life, jewelled },
		})))
		for _, start in ipairs({ base, scaled, radius, special, empty }) do
			assert.is_true(start.minimum > 0)
			support.assert_near(start.best, start.minimum)
		end
		-- On the real site 45 is too low for this search, and 60 is enough.
		assert.is_true(base.minimum > 60 and base.minimum < 75, base.minimum)
		support.assert_near(base.minimum * 10, scaled.minimum)
		-- The half that PoB asks for alone.
		support.assert_near(90.15594541910332, filled.minimum)
		assert.is_true(filled.minimum > filled.best)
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

	it("generates a query for a jewel socket, with the mods of the jewel type", function()
		local base, radius, defence = unpack(generate_all({
			{ '{"slot": "Jewel 61419", "jewelType": "Base"}' },
			{ '{"slot": "Jewel 61419", "jewelType": "Radius"}' },
			{ '{"slot": "Jewel 32763", "jewelType": "Base", "statWeights": [{"stat": "TotalEHP", "weightMult": 1}]}' },
		}))
		for _, output in ipairs({ base, radius, defence }) do
			assert.are.same({ category = { option = "jewel" }, rarity = { option = "nonunique" } },
				output.query.filters.type_filters.filters)
			assert.is_true(#output.mods > 0)
		end
		assert.are.equal("Jewel 61419", base.slot)
		assert.are.equal("Jewel 32763", defence.slot)
		assert.is_not_nil(by_id(base.mods)["explicit.stat_2974417149"])
		local function in_radius(output)
			return #tablex.filter(output.mods, function(mod)
				return mod.text:find("in Radius", 1, true)
			end)
		end
		assert.are.equal(0, in_radius(base))
		assert.is_true(in_radius(radius) > 0)
		-- A radius jewel has no other explicit mods.
		assert.is_nil(by_id(radius.mods)["explicit.stat_2974417149"])
	end)

	it("generates the same query for a jewel socket whatever view the build was saved in", function()
		for _, jewel_type in ipairs({ "Base", "Radius" }) do
			local request = '{"slot": "Jewel 61419", "jewelType": "' .. jewel_type .. '"}'
			local items, import = unpack(generate_all({ { request }, { request, saved_in("IMPORT") } }))
			assert.are.same(items, import)
		end
	end)

	-- PoB keeps the mods of a radius jewel between calculations, and gives those of the last
	-- one to the first passive that it adds up after the jewel changes.
	it("weighs each mod of a radius jewel by what it adds to every passive in the radius", function()
		local mod = by_id(generate('{"slot": "Jewel 32763", "jewelType": "Radius", '
			.. '"statWeights": [{"stat": "CombinedDPS", "weightMult": 1}]}').mods)["explicit.stat_1137305356"]
		local line = mod.text:gsub("#", string.format("%.0f", mod.contribution / mod.weight))
		local builds = { support.fixture_xml, support.with_jewel("32763",
			"Rarity: Rare\nDoom Eye\nTime-Lost Sapphire\nRadius: Small\nImplicits: 0\n" .. line) }
		local damage = tablex.imap(function(result)
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
			return decode(result.stdout).stats.CombinedDPS
		end, support.run_all(tablex.imap(function(build)
			return { { "stats", support.build_file(build) } }
		end, builds)))
		support.assert_near((damage[2] / damage[1] - 1) * 1000, mod.contribution)
	end)

	it("generates a query for the jewel socket of an item, also when it takes only one base", function()
		local build = support.with_item("Ring 1", table.concat({ "Rarity: Unique", "Safrin's Resolve", "Ring",
			"Sockets: J", "Implicits: 0", "You can only Socket Ruby Jewels in this item" }, "\n"))
		local output = generate('{"slot": "Ring 1 Jewel Socket 1", "jewelType": "Base"}', build)
		assert.are.equal("jewel", output.query.filters.type_filters.filters.category.option)
		assert.is_not_nil(by_id(output.mods)["explicit.stat_2974417149"])
	end)

	local function special_request(name, rest)
		return '{"slot": "Jewel 61419", "special": {"itemName": "' .. name .. '"}' .. (rest or "") .. "}"
	end

	it("generates a query for each special jewel, by its name and with the mods only it has", function()
		local jewels = {
			{ name = "Megalomaniac", type = "Diamond", text = "^Allocates " },
			{ name = "Heart of the Well", type = "Diamond", text = "" },
			{ name = "Against the Darkness", type = "Time-Lost Diamond", text = " Passive Skills in Radius also grant " },
			{ name = "Pale Sovereign's Demand", type = "Diamond", text = "^Grants .* Affinity$" },
		}
		local outputs = generate_all(tablex.imap(function(jewel)
			return { special_request(jewel.name) }
		end, jewels))
		for index, jewel in ipairs(jewels) do
			local output = outputs[index]
			assert.are.equal(jewel.name, output.query.name)
			assert.are.equal(jewel.type, output.query.type)
			-- An empty one would be printed as a list.
			assert.is_nil(output.query.filters)
			assert.is_true(#output.mods > 0, jewel.name)
			for _, mod in ipairs(output.mods) do
				if mod.tradeId:find("^explicit") or jewel.name == "Megalomaniac" then
					assert.is_truthy(mod.text:find(jewel.text), jewel.name .. ": " .. mod.text)
				end
			end
		end
	end)

	it("puts the filters of the request in the query of a special jewel", function()
		local filtered = generate(special_request("Heart of the Well",
			', "maxPrice": 5, "maxPriceType": "divine", "includeCorrupted": false'))
		assert.are.same({
			misc_filters = { disabled = false, filters = { corrupted = { option = "false" } } },
			trade_filters = { filters = { price = { option = "divine", max = 5 } } },
		}, filtered.query.filters)
	end)

	-- PoB adds the passives to the build with the current jewel, but compares it with the
	-- build with a blank one, which would count the current jewel in each passive.
	it("weighs the passives of a Megalomaniac without the jewel in the socket", function()
		local jewelled = support.with_jewel("61419",
			"Rarity: Rare\nDoom Eye\nEmerald\nImplicits: 0\n+500 to maximum Life")
		local request = special_request("Megalomaniac", ', "statWeights": [{"stat": "Life", "weightMult": 1}]')
		local empty, filled = unpack(generate_all({ { request }, { request, jewelled } }))
		local alone = by_id(empty.mods)
		assert.are.equal(#empty.mods, #filled.mods)
		for _, mod in ipairs(filled.mods) do
			assert.is_true(mod.contribution < alone[mod.tradeId].contribution, mod.text)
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
		-- Without the corrupted mods, which take the room of some of these.
		local outputs = generate_all({
			{ '{"slot": "Ring 1", "includeCorrupted": false}' },
			{ '{"slot": "Belt", "includeCorrupted": false}' },
		})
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
			{ '{"slot": "Ring 1", "includeRunicWard": "no"}', "'includeRunicWard' must be true or false" },
			{ '{"slot": "Ring 1", "includeRunicWard": null}', "'includeRunicWard' must be true or false" },
			{ '{"slot": "Ring 1", "includeRunes": 1}', "'includeRunes' must be true or false" },
			{ '{"slot": "Ring 1", "limit": 0}', "'limit' must be a whole number from 1 to 50" },
			{ '{"slot": "Ring 1", "limit": 51}', "'limit' must be a whole number from 1 to 50" },
			{ '{"slot": "Ring 1", "constraints": "none"}', "'constraints' must be one of: strict, cap, aggregate" },
			{ '{"slot": "Helmet", "runes": "all"}', "'runes' must be one of: best, listed, or a list of names" },
			{ '{"slot": "Helmet", "runes": {}}', "'runes' must be one of: best, listed, or a list of names" },
			{ '{"slot": "Helmet", "runes": null}', "'runes' must be one of: best, listed, or a list of names" },
			{ '{"slot": "Helmet", "runes": []}', "'runes' must have at least one name" },
			{ '{"slot": "Helmet", "runes": ["Greater Storm Rune", 1]}', "'runes[1]' must be a text" },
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
			{ '{"slot": "Jewel 61419", "jewelType": "Any"}', "'jewelType' must be one of: Base, Radius" },
			{ '{"slot": "Jewel 61419", "special": "Megalomaniac"}', "'special' must be an object" },
			{ '{"slot": "Jewel 61419", "special": {}}', "missing field 'special.itemName'" },
			{ '{"slot": "Jewel 61419", "special": {"itemName": "Megalomaniac", "nodes": 2}}', "unknown field 'special.nodes'" },
			{ '{"slot": "Jewel 61419", "special": {"itemName": "Watcher\'s Eye"}}', "'special.itemName' must be one of: "
				.. "Megalomaniac, Heart of the Well, Against the Darkness, Pale Sovereign's Demand" },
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

	it("names the rune that PoB does not know or that fits no item of the slot", function()
		assert_refused({
			{ '{"slot": "Helmet", "runes": ["Greater Storm Rune", "Great Storm Rune"]}',
				"unknown rune 'Great Storm Rune' in 'runes[1]'; runes for 'Helmet': " },
			{ '{"slot": "Helmet", "runes": ["None"]}', "unknown rune 'None' in 'runes[0]'" },
			{ '{"slot": "Helmet", "runes": ["Fenumus\' Rune of Spinning"]}',
				"the rune 'Fenumus' Rune of Spinning' in 'runes[0]' does not fit 'Helmet'; runes for 'Helmet': " },
			-- The item in the slot is a wand.
			{ '{"slot": "Weapon 1", "runes": ["Countess Seske\'s Rune of Archery"]}', "does not fit 'Weapon 1'" },
			{ '{"slot": "Flask 1", "runes": ["Greater Storm Rune"]}', "does not fit 'Flask 1'; runes for 'Flask 1': none" },
			-- The rings that take runes count as gloves.
			{ '{"slot": "Ring 1", "runes": ["Tzamoto\'s Soul Core of Ferocity"]}', "does not fit 'Ring 1'" },
			{ '{"slot": "Jewel 61419", "jewelType": "Base", "runes": ["Greater Storm Rune"]}', "does not fit 'Jewel 61419'" },
		})
	end)

	-- Darkness Enthroned is a belt with sockets, which counts as an item of another slot. Some bases
	-- of jewellery do so too, such as Grasping Ring and Corona Amulet.
	it("takes the runes that fit only some items of the slot", function()
		for _, result in ipairs(run_all({
			{ '{"slot": "Belt", "runes": ["Greater Storm Rune", "Tzamoto\'s Soul Core of Ferocity"]}' },
			{ '{"slot": "Weapon 1", "runes": ["Ancient Rune of Decay"]}' },
			{ '{"slot": "Ring 1", "runes": ["Greater Storm Rune", "Fenumus\' Rune of Spinning"]}' },
			{ '{"slot": "Amulet", "runes": ["Tzamoto\'s Soul Core of Ferocity"]}' },
		})) do
			assert.are.equal(0, result.code, result.stdout)
		end
	end)

	it("lists the valid slots for a slot that is unknown or not supported", function()
		assert_refused(tablex.imap(function(slot)
			return { '{"slot": "' .. slot .. '"}', "'slot' '" .. slot .. "'; slots: Weapon 1, Weapon 2, Helmet, "
				.. "Body Armour, Gloves, Boots, Amulet, Ring 1, Ring 2, Belt, Flask 1, Flask 2" }
		end, { "Hat", "Charm 1", "Weapon 1 Swap" }))
	end)

	it("lists the jewel types when a jewel socket has none, and refuses one for another slot", function()
		assert_refused({
			{ '{"slot": "Jewel 61419"}', "missing field 'jewelType' for 'Jewel 61419'; types: Base, Radius" },
			{ '{"slot": "Ring 1", "jewelType": "Base"}', "'jewelType' is only for a jewel socket, not for 'Ring 1'" },
			{ '{"slot": "Ring 1", "special": {"itemName": "Megalomaniac"}}',
				"'special' is only for a jewel socket, not for 'Ring 1'" },
			{ '{"slot": "Jewel 61419", "jewelType": "Base", "special": {"itemName": "Megalomaniac"}}',
				"'jewelType' does not go with 'special'" },
		})
	end)

	it("refuses to leave corrupted items out for a jewel that is always corrupted", function()
		local cases = {}
		for index, name in ipairs({ "Megalomaniac", "Pale Sovereign's Demand" }) do
			cases[index] = { '{"slot": "Jewel 61419", "includeCorrupted": false, "special": {"itemName": "' .. name .. '"}}',
				"'includeCorrupted' cannot be false for '" .. name .. "', which is always corrupted" }
		end
		assert_refused(cases)
	end)

	it("lists the sockets that take a special jewel for one that takes only other jewels", function()
		local sinister = support.replace(support.fixture_xml, "Take 102 Fire Damage when you Ignite an Enemy",
			"Allocates 1 Sinister Jewel sockets")
		local special = '"special": {"itemName": "Megalomaniac"}}'
		local unknown = support.error_of(run_all({ { '{"slot": "Jewel 1", ' .. special, sinister } })[1])
		local socket = unknown.message:gsub("Jewel 32763", ""):gsub("Jewel 61419", ""):match("in the build: .*(Jewel %d+)")
		local result = run_all({ { '{"slot": "' .. socket .. '", ' .. special, sinister } })[1]
		assert.are.same({ code = "invalid_request", message = "'slot' '" .. socket
			.. "' does not take the 'special' 'Megalomaniac'; sockets that do: Jewel 32763, Jewel 61419"
			.. "; see `pob-agent trade --help`" }, support.error_of(result))
	end)

	it("lists the allocated jewel sockets for one that is not", function()
		local none = support.fixture_xml:gsub(",32763,", ","):gsub(",61419,", ",")
		assert.is_nil(none:find('nodes="[^"]*61419'))
		local results = run_all({
			{ '{"slot": "Jewel 21984", "jewelType": "Base"}' },
			{ '{"slot": "Jewel 1", "jewelType": "Base"}' },
			{ '{"slot": "Jewel 61419", "jewelType": "Base"}', none },
		})
		local expected = {
			"'slot' 'Jewel 21984' is not an allocated jewel socket; those in the build: Jewel 32763, Jewel 61419",
			"'slot' 'Jewel 1' is not an allocated jewel socket; those in the build: Jewel 32763, Jewel 61419",
			"'slot' 'Jewel 61419' is not an allocated jewel socket; those in the build: none",
		}
		for index, result in ipairs(results) do
			assert.are.same({ code = "invalid_request", message = expected[index] .. "; see `pob-agent trade --help`" },
				support.error_of(result))
		end
	end)

	-- PoB tells the allocated sockets from the others only when it draws the Items view.
	it("refuses a socket that is not allocated whatever view the build was saved in", function()
		local request = '{"slot": "Jewel 21984", "jewelType": "Base"}'
		local results = run_all(tablex.imap(function(view)
			return { request, saved_in(view) }
		end, { "ITEMS", "IMPORT", "TREE" }))
		for _, result in ipairs(results) do
			assert.are.same({ code = "invalid_request", message = "'slot' 'Jewel 21984' is not an allocated jewel socket; "
				.. "those in the build: Jewel 32763, Jewel 61419; see `pob-agent trade --help`" }, support.error_of(result))
		end
	end)

	it("takes an anoint id in `requiredMods` and `blockedMods`, in the right group", function()
		local anoint = '"tradeId": "enchant.stat_2954116742|35324"'
		local output = generate('{"slot": "Amulet", "requiredMods": [{' .. anoint .. '}], '
			.. '"blockedMods": [{"tradeId": "enchant.stat_2954116742|16330"}]}')
		local groups = tablex.imap(function(group)
			return tablex.imap(function(filter)
				return filter.id
			end, group.filters)
		end, output.query.stats)
		assert.are.same({ "enchant.stat_2954116742|35324" }, groups[2])
		assert.are.same({ "enchant.stat_2954116742|16330" }, groups[3])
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
		local weigh_implicits = 'self:GenerateModWeights(self.modData["Implicit"])'
		local exe = support.patched_pob("Classes/TradeQueryGenerator.lua", function(text)
			return support.replace(text, weigh_implicits, 'error("broken weights")')
		end)

		local result = support.run({ "trade", support.fixture, "--request", "-", "--query-only" },
			{ exe = exe, stdin = '{"slot": "Ring 1"}' })
		assert.are.equal(1, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.is_nil(output.query)
		assert.are.equal("query_failed", output.error.code)
		assert.is_truthy(output.error.message:find("broken weights", 1, true), output.error.message)
	end)
end)
