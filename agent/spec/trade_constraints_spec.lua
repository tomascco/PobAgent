local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local handmade_box, by_seller = trade_site.handmade_box, trade_site.by_seller
local search_all, output_of = trade_site.search_all, trade_site.output_of

after_each(support.clean_up)

-- What the ring in the slot gives, besides 25% to Cold Resistance, as every ring here.
local equipped = {
	fire = "+35% to Fire Resistance", life = "+29 to maximum Life", evasion = "+133 to Evasion Rating",
	damage = "31% increased Chaos Damage", intelligence = "+32 to Intelligence",
	regeneration = "11.1 Life Regeneration per second",
}

-- A listing of the ring in the slot. `other` replaces some of its mods, by their names in
-- `equipped`, and adds those in its list.
local function ring(id, other)
	local mods = tablex.values(tablex.merge(equipped, other or {}, true))
	return trade_site.listing(id, { explicitMods = tablex.imap(function(line)
		return { description = line }
	end, mods) })
end

-- The fixture without Eldritch Battery, which leaves it with no Energy Shield.
local function with_energy_shield()
	return support.build_file(support.replace(support.fixture_xml, ",57513,", ","))
end

-- The values of a stat of the build before and after the listing.
local function values(listing, stat)
	for _, change in ipairs(listing.changes) do
		if change.stat == stat then
			return { change.before, change.after }
		end
	end
	return nil
end

-- Searches the listings without a constraint and with one. Returns both by seller, and the
-- output of the second. At most 10 listings, which fit in one fetch.
local function constrained(mode, listings, build)
	local results = search_all({
		{ handmade_box(listings), build = build },
		{ handmade_box(listings), build = build, fields = '"constraints": "' .. mode .. '"' },
	})
	local output = output_of(results[2])
	return by_seller(output_of(results[1])), by_seller(output), output
end

local function assert_names(expected, listings)
	local names = tablex.keys(listings)
	table.sort(names)
	assert.are.same(expected, names)
end

-- Fails unless the listing named after each stat lowers that one and none of the others.
local function assert_each_lowers_its_own(stats, listings)
	for _, lowered in ipairs(stats) do
		for _, stat in ipairs(stats) do
			local value = values(listings[lowered], stat)
			assert.are.equal(stat == lowered, value ~= nil and value[2] < value[1], lowered .. " and " .. stat)
		end
	end
end

describe("the constraint", function()
	it("strict keeps the listings that lower no defence, by the final stats of the build", function()
		local all, kept, output = constrained("strict", {
			ring("same"),
			-- Less of the resistance in one mod, but not in all.
			ring("spread", { fire = "+20% to Fire Resistance", "+15% to all Elemental Resistances" }),
			-- Turns 1% of the excess into resistance.
			ring("higher maximum", { "+1% to maximum Fire Resistance" }),
			ring("less damage", { damage = "5% increased Chaos Damage" }),
			ring("less fire", { fire = "+34% to Fire Resistance" }),
			ring("lower maximum", { "-1% to maximum Fire Resistance" }),
			ring("less cold", { "-1% to Cold Resistance" }),
			ring("less lightning", { "-1% to Lightning Resistance" }),
			ring("less chaos", { "-1% to Chaos Resistance" }),
		})
		assert_names({ "higher maximum", "less damage", "same", "spread" }, kept)
		assert.are.equal(5, output.counts.dropped.constraint)
		assert.are.same({ 10, 9 }, values(all["higher maximum"], "FireResistOverCap"))
		assert.are.same({ 10, 9 }, values(all["less fire"], "FireResistOverCap"))
		assert.are.same({ 78, 77 }, values(all["lower maximum"], "FireResist"))
		assert.are.same({ 13, 12 }, values(all["less cold"], "ColdResistOverCap"))
		assert.are.same({ 1, 0 }, values(all["less lightning"], "LightningResistOverCap"))
		assert.are.same({ 15, 14 }, values(all["less chaos"], "ChaosResist"))
	end)

	it("strict drops the listings that lower Life, Energy Shield, Armour, Evasion or Total EHP", function()
		local all, kept, output = constrained("strict", {
			ring("same"),
			ring("more", { life = "+60 to maximum Life", evasion = "+200 to Evasion Rating", "+20 to maximum Energy Shield",
				"+20 to Armour" }),
			ring("Life", { life = "+20 to maximum Life", "+100 to maximum Energy Shield" }),
			ring("EnergyShield", { life = "+100 to maximum Life", "-5 to maximum Energy Shield" }),
			ring("Armour", { life = "+100 to maximum Life", "-10 to Armour" }),
			ring("Evasion", { life = "+100 to maximum Life", evasion = "+100 to Evasion Rating" }),
			ring("TotalEHP", { "5% increased Damage taken" }),
		}, with_energy_shield())
		assert_names({ "more", "same" }, kept)
		assert.are.equal(5, output.counts.dropped.constraint)
		local stats = { "Life", "EnergyShield", "Armour", "Evasion", "TotalEHP" }
		assert_each_lowers_its_own(stats, all)
	end)

	it("cap keeps the listings that leave the capped resistances with at least their value of today", function()
		local all, kept, output = constrained("cap", {
			ring("less excess", { fire = "+34% to Fire Resistance" }),
			ring("no excess", { fire = "+25% to Fire Resistance" }),
			-- 78% of a maximum of 79%.
			ring("below a higher maximum", { fire = "+25% to Fire Resistance", "+1% to maximum Fire Resistance" }),
			-- Chaos Resistance is below its cap today.
			ring("less of the rest", { life = "+5 to maximum Life", evasion = "+5 to Evasion Rating",
				"-20% to Chaos Resistance" }),
			ring("less fire", { fire = "+24% to Fire Resistance" }),
			ring("lower maximum", { "-1% to maximum Fire Resistance" }),
			ring("less cold", { "-14% to Cold Resistance" }),
			-- To the 75% that is the game's own cap.
			ring("less lightning", { "-2% to Lightning Resistance" }),
		})
		assert_names({ "below a higher maximum", "less excess", "less of the rest", "no excess" }, kept)
		assert.are.equal(4, output.counts.dropped.constraint)
		assert.is_nil(values(all["less excess"], "FireResist"))
		assert.are.same({ 10, 0 }, values(all["no excess"], "FireResistOverCap"))
		assert.are.same({ 15, -5 }, values(all["less of the rest"], "ChaosResist"))
		-- It is at the new cap, with even more excess.
		assert.are.same({ 78, 77 }, values(all["lower maximum"], "FireResist"))
		assert.are.same({ 10, 11 }, values(all["lower maximum"], "FireResistOverCap"))
		assert.are.same({ 78, 77 }, values(all["less fire"], "FireResist"))
		assert.are.same({ 77, 76 }, values(all["less cold"], "ColdResist"))
		assert.are.same({ 76, 75 }, values(all["less lightning"], "LightningResist"))
	end)

	it("aggregate keeps the listings that lower neither Total EHP nor a maximum hit", function()
		local life = "+200 to maximum Life"
		local all, kept, output = constrained("aggregate", {
			ring("same"),
			-- The Life makes up for the resistance.
			ring("trade", { life = "+100 to maximum Life", evasion = "+100 to Evasion Rating", "-1% to Chaos Resistance" }),
			ring("TotalEHP", { evasion = "+5 to Evasion Rating" }),
			ring("PhysicalMaximumHitTaken", { life = life, "6% increased Physical Damage taken" }),
			ring("FireMaximumHitTaken", { life = life, "20% increased Fire Damage taken" }),
			ring("ColdMaximumHitTaken", { life = life, "20% increased Cold Damage taken" }),
			ring("LightningMaximumHitTaken", { life = life, "20% increased Lightning Damage taken" }),
			ring("ChaosMaximumHitTaken", { life = life, "20% increased Chaos Damage taken" }),
		})
		assert_names({ "same", "trade" }, kept)
		assert.are.equal(6, output.counts.dropped.constraint)
		assert.are.same({ 15, 14 }, values(all.trade, "ChaosResist"))
		local stats = { "PhysicalMaximumHitTaken", "FireMaximumHitTaken", "ColdMaximumHitTaken",
			"LightningMaximumHitTaken", "ChaosMaximumHitTaken", "TotalEHP" }
		assert_each_lowers_its_own(stats, all)
	end)
end)

-- PoB's Total EHP counts far too much for Runic Ward.
describe("the Runic Ward of the listings and of the equipped item", function()
	local runic_ward = "+35 to maximum Runic Ward"

	-- The listings, by seller, that are left with the constraint, with the constraint and
	-- `includeRunicWard`, and with neither.
	local function kept_by_default_and_with_ward(mode, listings, build)
		local constraint = '"constraints": "' .. mode .. '"'
		local by_request = tablex.imap(function(result)
			return by_seller(output_of(result))
		end, search_all({
			{ handmade_box(listings), build = build, fields = constraint },
			{ handmade_box(listings), build = build, fields = constraint .. ', "includeRunicWard": true' },
			{ handmade_box(listings), build = build },
		}))
		return by_request[1], by_request[2], by_request[3]
	end

	-- Fails unless the listing lowers the stat without its Runic Ward, and raises it with it.
	local function assert_hides(stat, without, with)
		local lowered, raised = values(without, stat), values(with, stat)
		assert.is_true(lowered[2] < lowered[1], stat)
		assert.is_true(raised[2] > raised[1], stat)
	end

	it("hides no loss of Total EHP from strict", function()
		local loss = "5% increased Damage taken"
		local default, with_ward, all = kept_by_default_and_with_ward("strict", {
			ring("same"), ring("loss", { loss }), ring("hidden loss", { loss, runic_ward }),
		})
		assert_hides("TotalEHP", all.loss, all["hidden loss"])
		assert_names({ "same" }, default)
		assert_names({ "hidden loss", "same" }, with_ward)
	end)

	it("hides no loss of Total EHP or of a maximum hit from aggregate", function()
		local less_evasion = "+5 to Evasion Rating"
		-- The Evasion makes up for the Life in Total EHP, but not in the maximum hits.
		local life, more_evasion = "+20 to maximum Life", "+600 to Evasion Rating"
		local default, with_ward, all = kept_by_default_and_with_ward("aggregate", {
			ring("same"),
			ring("loss", { evasion = less_evasion }),
			ring("hidden loss", { evasion = less_evasion, runic_ward }),
			ring("hit loss", { life = life, evasion = more_evasion }),
			ring("hidden hit loss", { life = life, evasion = more_evasion, runic_ward }),
		})
		assert_hides("TotalEHP", all.loss, all["hidden loss"])
		assert_hides("PhysicalMaximumHitTaken", all["hit loss"], all["hidden hit loss"])
		local ehp = values(all["hit loss"], "TotalEHP")
		assert.is_true(ehp[2] > ehp[1])
		assert_names({ "same" }, default)
		assert_names({ "hidden hit loss", "hidden loss", "same" }, with_ward)
	end)

	-- The fixture with Runic Ward on the ring in the slot.
	local function warded_build()
		local last_mod = "{range:0.512821}(9.1-13) Life Regeneration per second"
		return support.build_file(support.replace(support.fixture_xml, last_mod, last_mod .. "\n" .. runic_ward))
	end

	for _, mode in ipairs({ "strict", "aggregate" }) do
		it("does not make " .. mode .. " drop a listing for having none", function()
			local default, with_ward = kept_by_default_and_with_ward(mode, {
				ring("without"), ring("with", { runic_ward }),
			}, warded_build())
			assert_names({ "with", "without" }, default)
			assert_names({ "with" }, with_ward)
			-- What changes is still what PoB calculates.
			assert.are.same({ 35, 0 }, values(default.without, "Ward"))
			local ehp = values(default.without, "TotalEHP")
			assert.is_true(ehp[1] > 2 * ehp[2])
			assert.are.same({}, default.with.changes)
		end)
	end

	it("makes no difference to cap", function()
		local less_fire = "+24% to Fire Resistance"
		local listings = {
			ring("without"), ring("with", { runic_ward }),
			ring("less fire", { fire = less_fire }), ring("less fire, with", { fire = less_fire, runic_ward }),
		}
		for _, build in ipairs({ support.fixture, warded_build() }) do
			local default, with_ward = kept_by_default_and_with_ward("cap", listings, build)
			assert_names({ "with", "without" }, default)
			assert_names({ "with", "without" }, with_ward)
		end
	end)
end)

describe("a constrained search", function()
	-- A ring that strict keeps and one that it drops. The gain rises with these amounts of
	-- Life, but not with all: PoB's Total EHP jumps at some, such as 50.
	local function good(id, amount)
		return ring(id, { life = "+" .. (amount or 30) .. " to maximum Life" })
	end
	local function bad(id)
		return ring(id, { life = "+5 to maximum Life" })
	end

	-- The answers to a search for the rings, fetched in blocks of these sizes.
	local function answers_for(rings, sizes)
		local answers = { trade_site.leagues, trade_site.found(tablex.imap(function(listing)
			return listing.id
		end, rings), 500) }
		local first = 1
		for _, size in ipairs(sizes) do
			answers[#answers + 1] = trade_site.fetched(tablex.sub(rings, first, first + size - 1))
			first = first + size
		end
		return answers
	end

	-- `kinds.count` rings, item1 and on: kinds[index] is the Life of a good one, and the others
	-- are bad.
	local function rings_of(kinds)
		return tablex.imap(function(index)
			return kinds[index] and good("item" .. index, kinds[index]) or bad("item" .. index)
		end, tablex.range(1, kinds.count))
	end

	local function sellers(output)
		return tablex.imap(function(listing)
			return listing.seller:match("^Seller of (.*)$")
		end, output.listings)
	end

	local function fetch_paths(box)
		return tablex.filter(trade_site.paths(box), function(path)
			return path:find("^api/trade2/fetch/") ~= nil
		end)
	end

	it("fetches more of the same search until it has as many as the limit", function()
		local enough = trade_site.sandbox(answers_for(
			rings_of({ count = 30, [1] = 80, [12] = 150, [15] = 100 }), { 3, 10, 10 }))
		local extra = trade_site.sandbox(answers_for(
			rings_of({ count = 30, [4] = 80, [5] = 150, [6] = 100 }), { 2, 10 }))
		local results = search_all({
			{ enough, fields = '"limit": 3, "constraints": "strict"' },
			{ extra, fields = '"limit": 2, "constraints": "strict"' },
		})

		local output = output_of(results[1])
		assert.are.same({ "item12", "item15", "item1" }, sellers(output))
		assert.are.same({ found = 500, fetched = 23, complete = true,
			dropped = { unparsed = 0, wrongSlot = 0, constraint = 20, overLimit = 0 } }, output.counts)
		assert.is_nil(output.searchWarnings)
		for _, listing in ipairs(output.listings) do
			local _, query = trade_site.linked(listing.url)
			assert.are.same({ input = listing.seller }, query.filters.trade_filters.filters.account)
		end
		assert.are.same({
			"api/trade2/fetch/item1,item2,item3?query=Query1",
			"api/trade2/fetch/" .. table.concat(trade_site.ids(13), ",", 4, 13) .. "?query=Query1",
			"api/trade2/fetch/" .. table.concat(trade_site.ids(23), ",", 14, 23) .. "?query=Query1",
		}, fetch_paths(enough))

		-- Of those left over the limit, the best are printed.
		output = output_of(results[2])
		assert.are.same({ "item5", "item6" }, sellers(output))
		assert.are.same({ found = 500, fetched = 12, complete = true,
			dropped = { unparsed = 0, wrongSlot = 0, constraint = 9, overLimit = 1 } }, output.counts)
	end)

	it("says so when the search has no more listings before the limit", function()
		local gone = trade_site.answer('{"result": [null, null]}')
		local some = answers_for(rings_of({ count = 13, [2] = 80 }), { 3, 10 })
		local none = answers_for(rings_of({ count = 4 }), { 2 })
		none[4] = gone
		local nothing = trade_site.found({}, 0)
		local boxes = { trade_site.sandbox(some), trade_site.sandbox(none),
			trade_site.sandbox({ trade_site.leagues, nothing, nothing, nothing, nothing, nothing }),
			trade_site.sandbox(answers_for(rings_of({ count = 3, [2] = 80, [3] = 100 }), { 2, 1 })) }
		local results = search_all({
			{ boxes[1], fields = '"limit": 3, "constraints": "strict"' },
			{ boxes[2], fields = '"limit": 2, "constraints": "strict"' },
			{ boxes[3], fields = '"limit": 2, "constraints": "strict"' },
			-- The last listing of the search is the one that was missing.
			{ boxes[4], fields = '"limit": 2, "constraints": "strict"' },
		})
		local outputs = tablex.imap(output_of, results)
		assert.are.same({ 1, 0, 0, 2 }, tablex.imap(function(output)
			return #output.listings
		end, outputs))
		assert.are.same({ 13, 2, 0, 3 }, tablex.imap(function(output)
			return output.counts.fetched
		end, outputs))
		assert.are.same({
			"the site returned no more listings for the search: with the constraint 'strict', "
				.. "1 of the 3 asked for are left",
		}, outputs[1].searchWarnings)
		assert.is_truthy(outputs[2].searchWarnings[1]:find(" 0 of the 2 ", 1, true))
		assert.is_truthy(outputs[3].searchWarnings[1]:find(" 0 of the 2 ", 1, true))
		assert.is_nil(outputs[4].searchWarnings)
	end)

	it("goes on to the incomplete searches, and links to the last one with a listing that is left", function()
		local part, few = rings_of({ count = 14, [13] = 80 }), { bad("few1") }
		local part_ids = trade_site.ids(14)
		local found_few = trade_site.found({ "few1" }, nil, "Few")
		local box = trade_site.sandbox({ trade_site.leagues, trade_site.found_part(part_ids, 2000, "Part"),
			trade_site.fetched(tablex.sub(part, 1, 10)), found_few, found_few, found_few, found_few,
			trade_site.fetched(few), trade_site.fetched(tablex.sub(part, 11, 14)) })
		local output = trade_site.search(box, '"limit": 2, "constraints": "strict"')
		assert.are.same({ "item13" }, sellers(output))
		assert.are.same({ found = 2000, fetched = 15, complete = false,
			dropped = { unparsed = 0, wrongSlot = 0, constraint = 14, overLimit = 0 } }, output.counts)
		assert.is_truthy(output.url:find("/Part$"), output.url)
	end)

	-- Each search has up to 50 ids, and the site limits how often listings are asked for.
	it("asks for more listings of only the best incomplete search", function()
		local nothing = trade_site.found({}, 0)
		local box = trade_site.sandbox({ trade_site.leagues,
			trade_site.found_part(trade_site.ids(12), 2000), trade_site.fetched(rings_of({ count = 10 })), nothing,
			trade_site.found_part({ "best1", "best2" }, 2000), nothing, nothing,
			trade_site.fetched({ bad("best1"), bad("best2") }) })
		local output = trade_site.search(box, '"limit": 2, "constraints": "strict"')
		assert.are.equal(12, output.counts.fetched)
		assert.are.same({
			"api/trade2/fetch/" .. table.concat(trade_site.ids(10), ",") .. "?query=Query1",
			"api/trade2/fetch/best1,best2?query=Query1",
		}, fetch_paths(box))
	end)

	-- The listing with that weight in the query.
	local function weighing(weight, item)
		item.item.pseudoMods = { { description = "Sum: " .. weight } }
		return item
	end

	it("goes on with the heaviest listings, not with those that raised the minimum weight", function()
		-- The first answer gives the light ones on the way.
		local light = tablex.imap(function(id)
			return weighing(500, id == "light1" and good(id, 150) or bad(id))
		end, trade_site.ids(10, "light"))
		local heavy = tablex.imap(function(id)
			return weighing(900, id == "heavy1" and good(id, 80) or bad(id))
		end, trade_site.ids(10, "heavy"))
		local light_ids = trade_site.ids(10, "light")
		local heavy_ids = tablex.insertvalues({ "best" }, trade_site.ids(10, "heavy"))
		local part = trade_site.found_part(light_ids, 2000)
		local rest = { trade_site.fetched({ weighing(1000, bad("best")) }), trade_site.fetched(heavy) }
		local complete = trade_site.sandbox({ trade_site.leagues, part, trade_site.fetched(light),
			trade_site.found(tablex.insertvalues(tablex.copy(heavy_ids), light_ids), nil, "Last"), unpack(rest) })
		local incomplete = trade_site.sandbox({ trade_site.leagues, part, trade_site.fetched(light), part, part, part,
			trade_site.found_part(heavy_ids, 2000, "Last"), unpack(rest) })
		local fields = '"limit": 1, "constraints": "strict"'
		local results = search_all({ { complete, fields = fields }, { incomplete, fields = fields } })
		for index, box in ipairs({ complete, incomplete }) do
			assert.are.same({ "heavy1" }, sellers(output_of(results[index])))
			assert.are.same({
				"api/trade2/fetch/" .. table.concat(light_ids, ",") .. "?query=Query1",
				"api/trade2/fetch/best?query=Last",
				"api/trade2/fetch/" .. table.concat(trade_site.ids(10, "heavy"), ",") .. "?query=Last",
			}, fetch_paths(box))
		end
	end)

	it("goes on with a listing of an earlier search when it weighs more than the next ones", function()
		local part = trade_site.found_part({ "a1000", "a980" }, 2000)
		local box = trade_site.sandbox({ trade_site.leagues, part,
			trade_site.fetched({ weighing(1000, bad("a1000")), weighing(980, good("a980", 150)) }), part, part, part,
			trade_site.found_part({ "b990", "b700", "b690" }, 2000, "Last"),
			trade_site.fetched({ weighing(990, bad("b990")) }),
			trade_site.fetched({ weighing(700, good("b700", 80)), weighing(690, bad("b690")) }) })
		local output = trade_site.search(box, '"limit": 1, "constraints": "strict"')
		assert.are.same({ "a980" }, sellers(output))
	end)

	it("replaces the listings that do not fit the slot too, and waits when the site limits it", function()
		local rings = rings_of({ count = 6, [3] = 80 })
		rings[1] = trade_site.listing("item1", { typeLine = "Amber Amulet" })
		local answers = answers_for(rings, { 1, 5 })
		-- Two requests every 2 seconds, of which PoB leaves one for the browser.
		answers[3] = trade_site.answer({ result = { rings[1] } }, 200, {
			"x-rate-limit-policy: trade-fetch-request-limit", "x-rate-limit-rules: Account",
			"x-rate-limit-account: 2:2:60", "x-rate-limit-account-state: 1:2:0" })
		local box = trade_site.sandbox(answers)
		local output, stderr = trade_site.search(box, '"limit": 1, "constraints": "cap"')
		assert.are.equal(1, #output.listings)
		assert.are.equal(1, output.counts.dropped.wrongSlot)
		-- 3 s, less the time that judging the first listing took.
		assert.is_truthy(stderr:find("Waiting [123] s"), stderr)
		assert.is_true(box.sent_at(4) - box.sent_at(3) >= 2)
	end)

	it("without `constraints` fetches no more and has only the counts it had", function()
		local rings = rings_of({ count = 12, [3] = 80 })
		rings[1] = trade_site.listing("item1", { typeLine = "Amber Amulet" })
		local box = trade_site.sandbox(answers_for(rings, { 3 }))
		local output = trade_site.search(box, '"limit": 3')
		assert.are.equal(2, #output.listings)
		assert.are.same({ found = 500, fetched = 3, complete = true,
			dropped = { unparsed = 0, wrongSlot = 1 } }, output.counts)
		assert.is_nil(output.searchWarnings)
		assert.are.equal(1, #fetch_paths(box))
	end)

	it("fails when the next listings cannot be fetched", function()
		local answers = answers_for(rings_of({ count = 6 }), { 2 })
		answers[4] = { exit = 7 }
		local result = search_all({ { trade_site.sandbox(answers), fields = '"limit": 2, "constraints": "strict"' } })[1]
		assert.are.equal("network_failed", support.error_of(result).code)
	end)
end)
