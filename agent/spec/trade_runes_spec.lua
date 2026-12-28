local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local handmade_box, by_seller = trade_site.handmade_box, trade_site.by_seller
local search_all, output_of = trade_site.search_all, trade_site.output_of
local assert_near, build_file, with_item = support.assert_near, support.build_file, support.with_item

after_each(support.clean_up)

-- What a listing says of each rune. The bonded lines, which the site also sends, change nothing here.
local rune_lines = {
	["Greater Storm Rune"] = "+18% to [Resistances|Lightning Resistance]",
	["Greater Desert Rune"] = "+18% to [Resistances|Fire Resistance]",
	["Greater Body Rune"] = "+75 to maximum Life",
	["Perfect Body Rune"] = "+90 to maximum Life",
	["Astrid's Creativity"] = "Can have 1 additional Crafted Modifier",
}

-- What the items in the slots give of Fire and Cold Resistance, so that a listing with it lacks
-- only their rune.
local resistances = tablex.imap(function(line)
	return { description = line }
end, { "+50 to maximum Life", "+40% to [Resistances|Fire Resistance]", "+40% to [Resistances|Cold Resistance]" })

-- A listing of an item at 20% quality, so that only its sockets can be adjusted. `runes` are the
-- names of those in its first sockets.
local function socketed(id, base, sockets, runes, fields)
	return trade_site.listing(id, tablex.merge({
		typeLine = base, implicitMods = {}, explicitMods = resistances,
		properties = { { name = "[Quality]", values = { { "+20%", 1 } } } },
		sockets = tablex.imap(function(index)
			return { group = index - 1, type = "rune" }
		end, sockets > 0 and tablex.range(1, sockets) or {}),
		runeMods = tablex.imap(function(name)
			return { description = rune_lines[name] }
		end, runes or {}),
	}, fields or {}, true))
end

-- The text of a listing with those runes, one in each of its sockets, as PoB saves an item.
local function with_runes(item, runes)
	local lines = { "Sockets:" .. (" S"):rep(#runes) }
	for _, name in ipairs(runes) do
		lines[#lines + 1] = "Rune: " .. name
	end
	local without = item:gsub("Sockets: [S ]*\n", ""):gsub("{enchant}{rune}[^\n]*\n", "")
	return (without:gsub("Implicits: %d+", function()
		return table.concat(lines, "\n") .. "\nImplicits: 0"
	end))
end

-- The gain of each build over the first one, by the default weights, and the stats of each. No
-- skill of the fixture is in Full DPS, so its damage is that of the main one.
local function printed(builds)
	local all = tablex.imap(function(result)
		return output_of(result).stats
	end, support.run_all(tablex.imap(function(text)
		return { { "stats", build_file(text) } }
	end, builds)))
	local function gain(stats, stat)
		return (stats[stat] / all[1][stat] - 1) * 100
	end
	return tablex.imap(function(stats)
		return (gain(stats, "TotalDPS") + 0.5 * gain(stats, "TotalEHP")) / 1.5
	end, all), all
end

-- Fails unless what changes with the listing is what `stats` prints for the build with it.
local function assert_worn(before, after, listing)
	local changed = {}
	for _, change in ipairs(listing.changes) do
		if change.kind == "player" then
			assert_near(before[change.stat], change.before, change.stat)
			assert_near(after[change.stat], change.after, change.stat)
			changed[change.stat] = true
		end
	end
	for stat, value in pairs(after) do
		assert.are.equal(value ~= before[stat], changed[stat] == true, stat)
	end
end

-- The fixture with an item in the slot that has only runes, one in each socket.
local function with_equipped_runes(slot, base, names)
	return build_file(with_item(slot, with_runes("Rarity: Rare\nDoom Loop\n" .. base .. "\nImplicits: 0", names)))
end

-- The rest of a request for the slot that weighs only one stat.
local function weighing(stat, slot, fields)
	return '"slot": "' .. slot .. '", "statWeights": [{"stat": "' .. stat .. '", "weightMult": 1}]'
		.. (fields and ", " .. fields or "")
end

-- The adjustment of a listing that ends up with other runes and, if given, other sockets.
local function changed(before, after, sockets)
	return { runes = { before = before, after = after }, sockets = sockets }
end

local body, storm, perfect = "Greater Body Rune", "Greater Storm Rune", "Perfect Body Rune"

describe("a listing with sockets", function()
	-- The helmet in the slot has the rune that keeps Lightning Resistance at the cap.
	it("is judged with the runes of the equipped item, as in the build with them", function()
		local output = output_of(search_all({
			{ handmade_box({ socketed("empty", "Iron Crown", 1) }), fields = '"slot": "Helmet", "constraints": "cap"' },
		})[1])
		local listing = output.listings[1]
		assert.are.same({ runes = { before = {}, after = { "Greater Storm Rune" } } }, listing.adjusted)
		assert.is_nil(listing.item:find("Storm", 1, true))
		local gains, stats = printed({ support.fixture_xml,
			with_item("Helmet", with_runes(listing.item, { "Greater Storm Rune" })), with_item("Helmet", listing.item) })
		assert_near(gains[2], listing.gainPercent)
		assert_worn(stats[1], stats[2], listing)
		assert_near(gains[3], listing.withoutRunes.gainPercent)
		assert.is_false(listing.withoutRunes.keepsConstraint)
	end)

	it("counts in the way with the largest gain, with no rune that is not common or equipped", function()
		local listings = { socketed("empty", "Iron Crown", 1), socketed("full", "Iron Crown", 1, { perfect }) }
		local box = function()
			return handmade_box(listings)
		end
		local fields = weighing("Life", "Helmet")
		local results = search_all({
			{ box(), fields = fields, build = with_equipped_runes("Helmet", "Iron Crown", { storm }) },
			{ box(), fields = fields, build = with_equipped_runes("Helmet", "Iron Crown", { perfect }) },
		})
		local with_storm, with_perfect = by_seller(output_of(results[1])), by_seller(output_of(results[2]))
		assert.are.same(changed({}, { body }), with_storm.empty.adjusted)
		assert.are.same(changed({}, { perfect }), with_perfect.empty.adjusted)
		assert.is_true(with_storm.empty.gainPercent > with_storm.empty.withoutRunes.gainPercent)
		assert.is_nil(with_storm.empty.withoutRunes.keepsConstraint)
		for _, listing in ipairs({ with_storm.full, with_perfect.full }) do
			assert.is_nil(listing.adjusted)
			assert.is_nil(listing.withoutRunes)
		end
	end)

	-- The base can have 3 sockets.
	it("gets as many sockets as the equipped item has, up to the limit of its base", function()
		local listings = {
			socketed("none", "Iron Crown", 0), socketed("one", "Iron Crown", 1), socketed("four", "Iron Crown", 4),
		}
		local results = search_all(tablex.imap(function(names)
			return { handmade_box(listings), fields = weighing("Life", "Helmet"),
				build = with_equipped_runes("Helmet", "Iron Crown", names) }
		end, { { storm, storm }, { perfect, perfect, perfect, perfect } }))
		local two, four = by_seller(output_of(results[1])), by_seller(output_of(results[2]))
		assert.are.same(changed({}, { body, body }, { before = 0, after = 2 }), two.none.adjusted)
		assert.are.same(changed({}, { body, body }, { before = 1, after = 2 }), two.one.adjusted)
		assert.are.same(changed({}, { body, body, body, body }), two.four.adjusted)
		assert.are.same(changed({}, { perfect, perfect, perfect }, { before = 1, after = 3 }), four.one.adjusted)
		assert.are.same(changed({}, { perfect, perfect, perfect, perfect }), four.four.adjusted)
	end)

	it("is judged with its own sockets when the slot is empty", function()
		local empty = support.replace(support.fixture_xml, 'itemId="5" itemPbURL="" name="Helmet"',
			'itemId="0" itemPbURL="" name="Helmet"')
		local listings = by_seller(output_of(search_all({
			{ handmade_box({ socketed("none", "Iron Crown", 0), socketed("one", "Iron Crown", 1) }),
				fields = weighing("Life", "Helmet"), build = build_file(empty) },
		})[1]))
		assert.is_nil(listings.none.adjusted)
		assert.are.same(changed({}, { body }), listings.one.adjusted)
	end)

	it("skips the runes that do not fit its type and keeps those bound to their socket", function()
		local mind = "Perfect Mind Rune"
		local results = search_all({
			{ handmade_box({ socketed("staff", "Ashen Staff", 4) }), fields = weighing("Mana", "Weapon 1"),
				build = with_equipped_runes("Weapon 1", "Dueling Wand", { "Ancient Rune of Decay", mind, mind, mind, mind }) },
			{ handmade_box({ socketed("bound", "Iron Crown", 2, { "Astrid's Creativity" }) }),
				fields = weighing("Life", "Helmet"), build = with_equipped_runes("Helmet", "Iron Crown", { storm, storm }) },
		})
		assert.are.same(changed({}, { mind, mind, mind, mind }), output_of(results[1]).listings[1].adjusted)
		assert.are.same(changed({ "Astrid's Creativity" }, { "Astrid's Creativity", body }),
			output_of(results[2]).listings[1].adjusted)
	end)

	it("is judged as it is when it cannot be changed, whatever the request says", function()
		local marks = { "corrupted", "mirrored", "sanctified" }
		local listings = tablex.imap(function(mark)
			return socketed(mark, "Iron Crown", 1, {}, { [mark] = true })
		end, marks)
		local results = search_all({
			{ handmade_box(listings), fields = '"slot": "Helmet"' },
			{ handmade_box(listings), fields = '"slot": "Helmet", "runes": ["Greater Body Rune"]' },
		})
		for _, result in ipairs(results) do
			local found = by_seller(output_of(result))
			local gains = printed({ support.fixture_xml, with_item("Helmet", found.corrupted.item) })
			for _, mark in ipairs(marks) do
				assert.is_nil(found[mark].adjusted)
				assert.is_nil(found[mark].withoutRunes)
				assert_near(gains[2], found[mark].gainPercent)
			end
		end
	end)
end)

describe("the constraint, with runes,", function()
	-- More Life would gain more, but Lightning Resistance needs one rune, or two with this loss.
	local loss = tablex.insertvalues({ { description = "-18% to [Resistances|Lightning Resistance]" } }, resistances)

	it("picks among the ways that keep it, and never drops a listing that keeps it for sale", function()
		local extra = tablex.insertvalues({ { description = "+20% to [Resistances|Lightning Resistance]" } }, resistances)
		local listings = {
			socketed("one", "Iron Crown", 1), socketed("two", "Iron Crown", 2), socketed("three", "Iron Crown", 3),
			socketed("two of two", "Iron Crown", 2, {}, { explicitMods = loss }),
			socketed("two of three", "Iron Crown", 3, {}, { explicitMods = loss }),
			socketed("two of one", "Iron Crown", 1, {}, { explicitMods = loss }),
			socketed("for sale", "Iron Crown", 1, { storm }),
			socketed("extra", "Iron Crown", 1, {}, { explicitMods = extra }),
		}
		local output = output_of(search_all({
			{ handmade_box(listings), fields = weighing("Life", "Helmet", '"constraints": "cap"') },
		})[1])
		local found = by_seller(output)
		assert.are.same(changed({}, { storm }), found.one.adjusted)
		assert.are.same(changed({}, { body, storm }), found.two.adjusted)
		assert.are.same(changed({}, { storm, body, body }), found.three.adjusted)
		assert.are.same(changed({}, { storm, storm }), found["two of two"].adjusted)
		assert.are.same(changed({}, { storm, storm, body }), found["two of three"].adjusted)
		assert.is_nil(found["two of one"])
		assert.are.equal(1, output.counts.dropped.constraint)
		assert.is_nil(found["for sale"].adjusted)
		assert.are.same(changed({}, { body }), found.extra.adjusted)
		assert.is_false(found.one.withoutRunes.keepsConstraint)
		assert.is_true(found.extra.withoutRunes.keepsConstraint)
	end)

	it("leaves the listing as it is for sale when only the runes of the request break it", function()
		local output = output_of(search_all({
			{ handmade_box({ socketed("for sale", "Iron Crown", 1, { storm }), socketed("empty", "Iron Crown", 1) }),
				fields = weighing("Life", "Helmet", '"constraints": "cap", "runes": ["Greater Body Rune"]') },
		})[1])
		assert.are.equal(1, #output.listings)
		assert.is_nil(output.listings[1].adjusted)
		assert.are.equal(1, output.counts.dropped.constraint)
	end)
end)

describe("the field `runes`", function()
	it("judges the listings only as they are for sale with \"listed\"", function()
		local listings = { socketed("empty", "Iron Crown", 1) }
		local results = search_all({
			{ handmade_box(listings), fields = '"slot": "Helmet", "runes": "listed"' },
			{ handmade_box(listings), fields = '"slot": "Helmet", "runes": "listed", "constraints": "cap"' },
			{ handmade_box(listings), fields = '"slot": "Helmet", "runes": "best"' },
		})
		local listing = output_of(results[1]).listings[1]
		assert.is_nil(listing.adjusted)
		assert.is_nil(listing.withoutRunes)
		assert.are.equal(1, output_of(results[2]).counts.dropped.constraint)
		assert_near(listing.gainPercent, output_of(results[3]).listings[1].withoutRunes.gainPercent)
	end)

	it("uses the runes of a list, in order, whatever they gain", function()
		local names = '"runes": ["Greater Desert Rune", "Perfect Storm Rune", "Greater Body Rune"]'
		local found = by_seller(output_of(search_all({
			{ handmade_box({ socketed("one", "Iron Crown", 1, { perfect }), socketed("two", "Iron Crown", 2) }),
				fields = weighing("Life", "Helmet", names) },
		})[1]))
		assert.are.same(changed({ perfect }, { "Greater Desert Rune" }), found.one.adjusted)
		assert.is_true(found.one.gainPercent < found.one.withoutRunes.gainPercent)
		assert.are.same(changed({}, { "Greater Desert Rune", "Perfect Storm Rune" }), found.two.adjusted)
	end)

	it("adds no socket that would stay empty", function()
		local listing = output_of(search_all({
			{ handmade_box({ socketed("one", "Iron Crown", 1) }),
				build = with_equipped_runes("Helmet", "Iron Crown", { storm, storm }),
				fields = weighing("Life", "Helmet", '"runes": ["Greater Body Rune"]') },
		})[1]).listings[1]
		assert.are.same(changed({}, { body }), listing.adjusted)
	end)
end)
