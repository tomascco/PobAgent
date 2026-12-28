local dkjson = require("dkjson")
local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local stats_of, changes_by_stat, assert_changes = trade_site.stats_of, trade_site.changes_by_stat,
	trade_site.assert_changes
local assert_near = support.assert_near

after_each(support.clean_up)

local function request_file(fields)
	local target = support.temp_dir(support.on_cleanup) .. "/request.json"
	support.write(target, type(fields) == "string" and fields or dkjson.encode(fields))
	return target
end

local function run_cases(cases)
	return support.run_all(tablex.imap(function(case)
		local args = { "anoints", case.build or support.fixture }
		if case.fields then
			args[#args + 1] = "--request"
			args[#args + 1] = request_file(case.fields)
		end
		return { args }
	end, cases))
end

local function anoints_all(cases)
	return tablex.imap(trade_site.output_of, run_cases(cases))
end

local function anoints(fields, build)
	return anoints_all({ { fields = fields, build = build } })[1]
end

-- The changes of an entry, keyed by stat, for the player.
local function assert_same_changes(expected, found)
	local left, right = changes_by_stat({ changes = expected }), changes_by_stat({ changes = found })
	assert.are.same(tablex.map(function() return true end, left), tablex.map(function() return true end, right))
	for stat, change in pairs(left) do
		assert_near(change.before, right[stat].before, stat)
		assert_near(change.after, right[stat].after, stat)
	end
end

local function xml_escape(text)
	return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- The build with the amulet's anoint replaced by the passive.
local function with_anoint(name)
	return support.replace(support.fixture_xml, "{enchant}Allocates Chakra of Sight",
		"{enchant}Allocates " .. xml_escape(name))
end

-- The default weighted gain of a build over another, from what `stats` prints. No skill of the
-- fixture is in Full DPS, so its damage is the main skill's.
local function default_gain(before, after)
	local function gain_of(stat)
		return (after.stats[stat] / before.stats[stat] - 1) * 100
	end
	return (gain_of("TotalDPS") + 0.5 * gain_of("TotalEHP")) / 1.5
end

describe("pob-agent anoints", function()
	it("ranks the amulet anoints, with recipes, stats, gain and changes", function()
		local output = anoints()
		assert.are.same({ name = "gui-build" }, output.build)
		assert.are.equal("Amulet", output.slot)
		assert.are.equal(10, #output.anoints)
		assert.is_truthy(output.warnings and output.warnings[1]:find("corrupted", 1, true),
			output.warnings and output.warnings[1])
		local seen = {}
		for index, entry in ipairs(output.anoints) do
			assert.is_string(entry.name)
			assert.is_table(entry.recipe)
			assert.is_true(#entry.recipe > 0)
			assert.is_true(#entry.stats > 0, entry.name)
			assert.is_number(entry.gainPercent)
			assert.is_table(entry.changes)
			assert.is_nil(seen[entry.name])
			seen[entry.name] = true
			if index > 1 then
				local previous = output.anoints[index - 1]
				assert.is_true(previous.gainPercent > entry.gainPercent
					or previous.gainPercent == entry.gainPercent and previous.name <= entry.name)
			end
		end
	end)

	it("orders the entries with the same gain by name", function()
		local output = anoints({ statWeights = { { stat = "MinionMana", weightMult = 1 } }, limit = 20 })
		assert.are.equal(20, #output.anoints)
		assert.are.equal(0, output.anoints[1].gainPercent)
		for index = 2, #output.anoints do
			local previous, entry = output.anoints[index - 1], output.anoints[index]
			assert.is_true(previous.gainPercent >= entry.gainPercent)
			if previous.gainPercent == entry.gainPercent then
				assert.is_true(previous.name < entry.name)
			end
		end
	end)

	it("leaves out passives already allocated in the tree, even when the item has one", function()
		local amulet = "Rarity: Rare\nDoom Loop\nAmber Amulet\nImplicits: 1\n"
			.. "{enchant}Allocates Arcane Intensity\n+100 to maximum Life"
		local output = anoints({ item = amulet, statWeights = { { stat = "MinionMana", weightMult = 1 } }, limit = 50 })
		assert.are.equal(50, #output.anoints)
		for _, entry in ipairs(output.anoints) do
			assert.are_not.equal("Arcane Intensity", entry.name)
		end
	end)

	it("gives the same changes and gains as `simulate` and `stats`", function()
		local output = anoints()
		local entries = { output.anoints[1], output.anoints[5], output.anoints[10] }
		local simulated = tablex.imap(function(entry)
			local request = request_file({ changes = { { slot = "Amulet", anoints = { entry.name } } } })
			return trade_site.output_of(support.run({ "simulate", support.fixture, "--request", request }))
		end, entries)
		local printed = stats_of(tablex.insertvalues({ support.fixture_xml },
			tablex.imap(function(entry) return with_anoint(entry.name) end, entries)))
		for index, entry in ipairs(entries) do
			assert_same_changes(simulated[index].changes, entry.changes)
			assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(entry))
			assert_near(default_gain(printed[1], printed[index + 1]), entry.gainPercent, entry.name)
		end
	end)

	it("ranks another item with `item` and `listing`, including the item's change", function()
		local amulet = "Rarity: Rare\nDoom Loop\nAmber Amulet\nImplicits: 0\n+100 to maximum Life"
		local by_item = anoints({ item = amulet, limit = 3 })
		assert.are.equal(3, #by_item.anoints)
		assert.is_nil(by_item.warnings)
		local folder = support.temp_dir(support.on_cleanup)
		local result = folder .. "/result.json"
		support.write(result, dkjson.encode({ listings = { {
			item = amulet, seller = "Someone", price = { amount = 1, currency = "divine" },
			url = "https://www.pathofexile.com/trade2/search/poe2/Standard/abc",
		} } }))
		local by_listing = anoints({ listing = { result = result, position = 1 }, limit = 3 })
		for index, entry in ipairs(by_item.anoints) do
			local in_listing = by_listing.anoints[index]
			assert.are.equal(entry.name, in_listing.name)
			assert_near(entry.gainPercent, in_listing.gainPercent, entry.name)
			assert_same_changes(entry.changes, in_listing.changes)
		end
		local top = by_item.anoints[1]
		local simulate_request = request_file({ changes = {
			{ slot = "Amulet", item = amulet, anoints = { top.name } },
		} })
		local simulated = trade_site.output_of(support.run({ "simulate", support.fixture, "--request", simulate_request }))
		assert_same_changes(simulated.changes, top.changes)
		local with_item = support.with_item("Amulet", amulet)
		local anointed = support.replace(amulet, "Implicits: 0",
			"Implicits: 1\n{enchant}Allocates " .. xml_escape(top.name))
		local with_anointed = support.with_item("Amulet", anointed)
		local printed = stats_of({ support.fixture_xml, with_item, with_anointed })
		assert.is_true(default_gain(printed[1], printed[3]) ~= default_gain(printed[1], printed[2]))
		assert_near(default_gain(printed[1], printed[3]), top.gainPercent, top.name)
	end)

	it("warns of the lines of a new item that PoB does not understand", function()
		local amulet = "Rarity: Rare\nDoom Loop\nAmber Amulet\nImplicits: 0\n+100 to maximum Life\n+5 to Splendid Nonsense"
		local result = support.temp_dir(support.on_cleanup) .. "/result.json"
		support.write(result, dkjson.encode({ listings = { {
			item = amulet, seller = "Someone", price = { amount = 1, currency = "divine" },
			url = "https://www.pathofexile.com/trade2/search/poe2/Standard/abc",
		} } }))
		local outputs = anoints_all({
			{ fields = { item = amulet, limit = 1 } },
			{ fields = { listing = { result = result, position = 1 }, limit = 1 } },
		})
		for index, place in ipairs({ "item", "listing" }) do
			assert.are.same({ "PoB does not understand, and does not count, these lines of Doom Loop, Amber Amulet in '"
				.. place .. "': +5 to Splendid Nonsense" }, outputs[index].warnings)
		end
	end)

	it("ranks each anoint alone on an item that can have several, and warns of those left out", function()
		local function strugglescream(...)
			local lines = tablex.imap(function(name) return "{enchant}Allocates " .. name end, { ... })
			return "Rarity: Unique\nStrugglescream\nStellar Amulet\nImplicits: " .. #lines .. "\n"
				.. table.concat(lines, "\n") .. (#lines > 0 and "\n" or "") .. "Can have 3 additional Instilled Modifiers"
		end
		local several = strugglescream("Beef", "Pure Energy")
		local outputs = anoints_all({
			{ fields = { item = several, limit = 1 } },
			{ fields = { item = strugglescream("Beef"), limit = 1 } },
			{ fields = { item = strugglescream(), limit = 1 } },
		})
		local function warning_of(names)
			return { "Strugglescream, Stellar Amulet can have more than one anoint, but each one is ranked alone, "
				.. "in place of all that it has: " .. names .. ". `simulate` takes several in 'anoints'" }
		end
		assert.are.same(warning_of("Beef, Pure Energy"), outputs[1].warnings)
		assert.are.same(warning_of("Beef"), outputs[2].warnings)
		assert.is_nil(outputs[3].warnings)
		local top = outputs[1].anoints[1]
		local request = request_file({ changes = { { slot = "Amulet", item = several, anoints = { top.name } } } })
		local simulated = trade_site.output_of(support.run({ "simulate", support.fixture, "--request", request }))
		assert_same_changes(simulated.changes, top.changes)
	end)

	it("accepts an adjusted listing", function()
		local helmet = "Rarity: Rare\nDoom Crown\nIron Crown\nQuality: 0\nSockets: S\nImplicits: 0\n"
			.. "This item can be anointed by Cassia\n+70 to maximum Life"
		local adjusted_helmet = "Rarity: Rare\nDoom Crown\nIron Crown\nQuality: 20\nSockets: S\n"
			.. "Rune: Greater Body Rune\nImplicits: 0\n"
			.. "This item can be anointed by Cassia\n+70 to maximum Life"
		local folder = support.temp_dir(support.on_cleanup)
		local function listing_file(name, adjusted)
			local result = folder .. "/" .. name .. ".json"
			support.write(result, dkjson.encode({ listings = { {
				item = helmet, seller = "Someone", price = { amount = 1, currency = "divine" },
				url = "https://www.pathofexile.com/trade2/search/poe2/Standard/abc",
				adjusted = adjusted,
			} } }))
			return result
		end
		local raw = listing_file("raw")
		local adjusted = listing_file("adjusted", {
			quality = { before = 0, after = 20 },
			runes = { before = {}, after = { "Greater Body Rune" } },
		})
		local outputs = anoints_all({
			{ fields = { slot = "Helmet", listing = { result = raw, position = 1 }, limit = 3 } },
			{ fields = { slot = "Helmet", listing = { result = adjusted, position = 1 }, limit = 3 } },
			{ fields = { slot = "Helmet", item = adjusted_helmet, limit = 3 } },
		})
		local from_raw, from_adjusted, from_item = outputs[1], outputs[2], outputs[3]
		for index, entry in ipairs(from_item.anoints) do
			local listed = from_adjusted.anoints[index]
			assert.are.equal(entry.name, listed.name)
			assert_near(entry.gainPercent, listed.gainPercent, entry.name)
			assert_same_changes(entry.changes, listed.changes)
		end
		local differs = false
		for index, entry in ipairs(from_adjusted.anoints) do
			local listed = from_raw.anoints[index]
			if entry.name ~= listed.name or entry.gainPercent ~= listed.gainPercent then
				differs = true
			end
		end
		assert.is_true(differs)
	end)

	it("takes the same request fields as `trade`, with the constraints and the limit", function()
		local amulet = "Rarity: Rare\nDoom Loop\nAmber Amulet\nImplicits: 1\n"
			.. "{enchant}Allocates Chakra of Life\n+100 to maximum Life"
		local outputs = anoints_all({
			{ fields = { item = amulet, constraints = "strict", limit = 5 } },
			{ fields = { item = amulet, limit = 5 } },
		})
		local strict, free = outputs[1], outputs[2]
		assert.are.equal("Amulet", strict.slot)
		assert.is_true(#strict.anoints >= 1 and #strict.anoints <= 5, #strict.anoints)
		assert.are.equal(5, #free.anoints)
		for _, entry in ipairs(strict.anoints) do
			local found = changes_by_stat(entry)
			for _, stat in ipairs({ "Life", "TotalEHP", "Armour", "Evasion", "EnergyShield" }) do
				if found[stat] then
					assert.is_true(found[stat].after >= found[stat].before, stat)
				end
			end
		end
		local dropped = false
		for _, entry in ipairs(free.anoints) do
			local found = changes_by_stat(entry)
			if found and found.Armour and found.Armour.after < found.Armour.before then
				local kept = false
				for _, strict_entry in ipairs(strict.anoints) do
					if strict_entry.name == entry.name then
						kept = true
					end
				end
				assert.is_false(kept, entry.name)
				dropped = true
			end
		end
		assert.is_true(dropped)
	end)

	it("refuses a slot whose item cannot be anointed and an item that does not fit", function()
		local cases = {
			{ { slot = "Ring 1" }, "cannot be anointed" },
			{ { slot = "Ring 2" }, "cannot be anointed" },
			{ { slot = "Hat" }, "Hat" },
			{ { slot = "Ring 1", item = "Rarity: Rare\nDoom Loop\nSapphire Ring\nImplicits: 0" }, "cannot be anointed" },
			{ { item = "Rarity: Rare\nDoom Crown\nIron Crown\nImplicits: 0" }, "does not take" },
			{ { item = "not an item" }, "item" },
		}
		local results = run_cases(tablex.imap(function(case)
			return { fields = case[1] }
		end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal("invalid_request", err.code, err.message)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
		end
	end)

	it("refuses a request with a field that is wrong or unknown", function()
		local cases = {
			{ '{"limit": 0}', "limit" },
			{ '{"limit": 51}', "limit" },
			{ '{"slot": 3}', "slot" },
			{ '{"constraints": "loose"}', "constraints" },
			{ '{"statWeights": [{"stat": "Spam", "weightMult": 1}]}', "Spam" },
			{ '{"statWeights": []}', "statWeights" },
			{ '{"item": "a", "listing": {"result": "x", "position": 1}}', "both" },
			{ '{"itme": "a"}', "itme" },
			{ '{"listing": {"result": "x", "position": 0}}', "position" },
		}
		local results = run_cases(tablex.imap(function(case)
			return { fields = case[1] }
		end, cases))
		for index, case in ipairs(cases) do
			local err = support.error_of(results[index])
			assert.are.equal("invalid_request", err.code, err.message)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
		end
	end)

	it("reads the request from standard input and lists the command in usage", function()
		local result = support.run({ "anoints", support.fixture, "--request", "-" }, { stdin = '{"limit": 1}' })
		local output = trade_site.output_of(result)
		assert.are.equal(1, #output.anoints)
		local usage = "pob-agent anoints <build> [--request <file>]"
		for _, args in ipairs({ { "anoints" }, { "unknown" } }) do
			local failed = support.run(args)
			assert.are.equal(2, failed.code)
			local err = support.decode(failed.stdout).error
			assert.are.equal("usage", err.code)
			assert.is_truthy(err.message:find(usage, 1, true), err.message)
		end
	end)
end)
