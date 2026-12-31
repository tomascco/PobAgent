-- The search for a unique item by its name: the query, the listings and their links.
local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local decode, error_of = support.decode, support.error_of
local leagues, ids, found, fetched = trade_site.leagues, trade_site.ids, trade_site.found, trade_site.fetched
local sandbox, search_all, output_of = trade_site.sandbox, trade_site.search_all, trade_site.output_of
local by_seller, paths, rolled_mod = trade_site.by_seller, trade_site.paths, trade_site.rolled_mod

after_each(support.clean_up)

local fireflower = '"slot": "Amulet", "unique": "Fireflower"'
-- With life as the only gain: Total EHP may go down while life goes up.
local by_life = fireflower .. ', "statWeights": [{"stat": "Life", "weightMult": 1}]'
local anoint = "enchant.stat_2954116742|35324"

-- Runs `trade --query-only` for each request, given by its fields as JSON text.
local function run_queries(requests)
	return support.run_all(tablex.imap(function(fields)
		return { { "trade", support.fixture, "--query-only", "--request", support.request_file("{" .. fields .. "}") } }
	end, requests))
end

local function outputs_of(requests)
	return tablex.imap(output_of, run_queries(requests))
end

describe("the query for a unique item", function()
	it("has the name and the base of the item, and neither a filter of rarity nor a weighted mod", function()
		local output = outputs_of({ fireflower })[1]
		assert.are.same({
			name = "Fireflower",
			type = "Solar Amulet",
			status = { option = "securable" },
			stats = { { type = "and", filters = {} }, { type = "not", filters = {} } },
		}, output.query)
		assert.are.same({}, output.mods)
		assert.are.equal("Amulet", output.slot)
		assert.are.equal("mainSkill", output.fullDpsSource)
	end)

	it("has the base that the item has now, and the name as the site writes it", function()
		local outputs = outputs_of({
			'"slot": "Body Armour", "unique": "Voll\'s Protector"',
			'"slot": "Weapon 1", "unique": "Mjölner"',
			'"slot": "Weapon 1", "unique": "Mjolner"',
		})
		assert.are.equal("Plated Vestments", outputs[1].query.type)
		assert.are.equal("Mjölner", outputs[2].query.name)
		assert.are.same(outputs[2].query, outputs[3].query)
	end)

	it("has the filters and the mods of the request, a required anoint too", function()
		local query = outputs_of({ fireflower .. [[, "maxPrice": 5, "maxPriceType": "divine", "maxLevel": 70,
			"includeCorrupted": false, "includeMirrored": false,
			"requiredMods": [{"tradeId": "]] .. anoint .. [["}, {"tradeId": "explicit.stat_599749213", "value": 3}],
			"blockedMods": [{"tradeId": "explicit.stat_3917489142"}] ]] })[1].query
		assert.are.equal("Fireflower", query.name)
		assert.are.equal("Solar Amulet", query.type)
		assert.are.same({
			trade_filters = { filters = { price = { option = "divine", max = 5 } } },
			req_filters = { disabled = false, filters = { lvl = { max = 70 } } },
			misc_filters = { disabled = false, filters = { mirrored = false, corrupted = { option = "false" } } },
		}, query.filters)
		assert.are.same({
			{ type = "and", filters = { { id = anoint }, { id = "explicit.stat_599749213", value = { min = 3 } } } },
			{ type = "not", filters = { { id = "explicit.stat_3917489142" } } },
		}, query.stats)
	end)

	it("does not need a mod that improves the build", function()
		local results = run_queries({
			'"slot": "Flask 1"', '"slot": "Flask 1", "unique": "Blood of the Warrior"',
		})
		assert.are.equal("no_weighted_mods", error_of(results[1]).code)
		assert.are.equal("Gargantuan Life Flask", output_of(results[2]).query.type)
	end)

	it("takes the runes that fit the unique item, whatever the slot has", function()
		local outputs = run_queries({
			'"slot": "Weapon 1", "unique": "Mjolner", "runes": ["Greater Storm Rune"]',
			'"slot": "Weapon 1", "unique": "Mjolner", "runes": ["No Rune"]',
		})
		assert.are.equal(0, outputs[1].code, outputs[1].stdout)
		assert.are.equal("invalid_request", error_of(outputs[2]).code)
	end)

	it("is refused for a name that PoB does not know or that does not fit the slot", function()
		local results = run_queries({
			'"slot": "Amulet", "unique": "Fireflour"', '"slot": "Ring 1", "unique": "Fireflower"',
			'"slot": "Amulet", "unique": "Megalomaniac"', '"slot": "Amulet", "unique": ""',
		})
		for index, start in ipairs({
			"unknown unique item 'Fireflour' in 'unique'; those for 'Amulet': ",
			"the unique item 'Fireflower' in 'unique' does not fit 'Ring 1'; those for 'Ring 1': ",
			"the unique item 'Megalomaniac' in 'unique' does not fit 'Amulet'; those for 'Amulet': ",
		}) do
			local err = error_of(results[index])
			assert.are.equal("invalid_request", err.code)
			assert.are.equal(start, err.message:sub(1, #start))
			assert.are.equal(index ~= 2, err.message:find(", Fireflower, ", 1, true) ~= nil)
			assert.is_nil(err.message:find("Megalomaniac", #start, true))
		end
		assert.are.equal("invalid_request", error_of(results[4]).code)
	end)

	it("is refused for a jewel socket, with the field that takes the jewels", function()
		for _, result in ipairs(run_queries({
			'"slot": "Jewel 61419", "unique": "Megalomaniac"',
			'"slot": "Jewel 61419", "jewelType": "Base", "unique": "Fireflower"',
		})) do
			assert.are.same({ code = "invalid_request", message = "'unique' is not for a jewel socket; use 'special', "
				.. "with one of: Megalomaniac, Heart of the Well, Against the Darkness, Pale Sovereign's Demand"
				.. "; see `pob-agent trade --help`" }, error_of(result))
		end
	end)
end)

-- The explicit mod of a Fireflower for its level of fire skills, as the site gives it.
local function fire_skills(levels)
	return rolled_mod("+" .. levels .. " to Level of all [Fire|Fire] Skills", 599749213, "", nil, nil, { { 1, 4 } })
end

-- A Fireflower as the site gives it. It says no weight when the query asks for none. `mods` are
-- the explicit ones and `price`, in exalted, replaces the 5 of the others.
local function amulet(id, mods, price)
	local listing = trade_site.listing(id, {
		rarity = "Unique", name = "Fireflower", typeLine = "Solar Amulet", baseType = "Solar Amulet",
		implicitMods = {}, explicitMods = mods,
	}, { amount = price or 5, currency = "exalted" })
	listing.item.pseudoMods = nil
	return listing
end

-- An amulet that only gives that much life, for listings with a known order of gain.
local function with_life(id, life, price)
	return amulet(id, { rolled_mod("+" .. life .. " to maximum Life", 3299347043) }, price)
end

-- The body of the request for the search that the box got, the second one after the leagues.
local function sent_body(box)
	return decode(box.curl.requests()[2].options["data-raw"])
end

local function sellers(output)
	return tablex.imap(function(listing)
		return listing.seller:match("^Seller of (.*)$")
	end, output.listings)
end

describe("the search for a unique item", function()
	it("asks once for the cheapest listings and orders them by gain", function()
		local listings = { with_life("cheap", 10, 1), with_life("best", 90, 2), with_life("dear", 50, 3) }
		local box = sandbox({ leagues, found({ "cheap", "best", "dear" }), fetched(listings) })
		local output = output_of(search_all({ { box, fields = by_life } })[1])
		local body = sent_body(box)
		assert.are.same({ price = "asc" }, body.sort)
		assert.are.equal("Fireflower", body.query.name)
		assert.are.same({ { type = "and", filters = {} }, { type = "not", filters = {} } }, body.query.stats)
		assert.are.equal("api/trade2/fetch/cheap,best,dear?query=Query1", paths(box)[3])
		assert.are.equal(4, #paths(box))
		assert.are.same({ "best", "dear", "cheap" }, sellers(output))
		assert.are.same({ found = 3, fetched = 3, complete = true, dropped = { unparsed = 0, wrongSlot = 0 } },
			output.counts)
	end)

	it("judges the cheapest up to the limit, and says whether the site returned all that it found", function()
		local function box_of(answer)
			return sandbox({ leagues, answer, fetched({ with_life("item1", 10), with_life("item2", 90) }) })
		end
		local fields = by_life .. ', "limit": 2'
		local all, too_many, cut = box_of(found(ids(3))), box_of(found(ids(3), 4)), box_of(trade_site.found_part(ids(3), 3))
		local results = search_all({ { all, fields = fields }, { too_many, fields = fields }, { cut, fields = fields } })
		for index, expected in ipairs({ { 3, true }, { 4, false }, { 3, false } }) do
			local output = output_of(results[index])
			assert.are.same({ "item2", "item1" }, sellers(output))
			assert.are.equal(expected[1], output.counts.found)
			assert.are.equal(expected[2], output.counts.complete)
		end
		for _, box in ipairs({ all, too_many, cut }) do
			assert.are.equal("api/trade2/fetch/item1,item2?query=Query1", paths(box)[3])
			assert.are.equal(4, #paths(box))
		end
	end)

	it("takes the next cheapest in place of those that break the constraint", function()
		local cheap = {}
		for index = 1, 10 do
			cheap[index] = with_life("cheap" .. index, 10)
		end
		local list = tablex.insertvalues(ids(10, "cheap"), { "dear" })
		local box = sandbox({ leagues, found(list), fetched(cheap), fetched({ with_life("dear", 90) }) })
		-- The equipped amulet gives more life than the cheap ones.
		local build = support.build_file(support.with_item("Amulet", table.concat({ "Rarity: RARE", "Old", "Solar Amulet",
			"Implicits: 0", "+50 to maximum Life" }, "\n")))
		local output = output_of(search_all({
			{ box, build = build, fields = by_life .. ', "constraints": "strict", "limit": 1' },
		})[1])
		assert.are.same({ "dear" }, sellers(output))
		assert.are.equal(10, output.counts.dropped.constraint)
	end)
end)

describe("the link of a unique item", function()
	local function links_of(listings, fields)
		local box = trade_site.handmade_box(listings)
		local output = output_of(search_all({ { box, fields = fireflower .. (fields or "") } })[1])
		return tablex.map(function(listing)
			return (select(2, trade_site.linked(listing.url)))
		end, by_seller(output)), sent_body(box).query
	end

	it("has the query of the search with the seller, the price and what the item rolled", function()
		local listing = amulet("item1", {
			fire_skills(3), rolled_mod("35% increased Mana Regeneration Rate", 789117908, "", nil, nil, { { 30, 40 } }),
		})
		local spirit = rolled_mod("+12 to [Spirit|Spirit]", 3981240776, nil, nil, nil, { { 10, 15 } })
		spirit.hash = "stat.implicit.stat_3981240776"
		listing.item.implicitMods = { spirit }
		local linked, query = links_of({ listing }, ', "maxPrice": 9, '
			.. '"requiredMods": [{"tradeId": "explicit.stat_599749213", "value": 2}]')
		local expected = tablex.deepcopy(query)
		expected.filters.trade_filters.filters = {
			account = { input = "Seller of item1" }, price = { option = "exalted", min = 5, max = 5 },
		}
		expected.stats[3] = { type = "and", filters = {
			{ id = "implicit.stat_3981240776", value = { min = 12, max = 12 } },
			{ id = "explicit.stat_599749213", value = { min = 3, max = 3 } },
			{ id = "explicit.stat_789117908", value = { min = 35, max = 35 } },
		} }
		assert.are.same(expected, linked.item1)
	end)

	it("has the value of each mod as the site compares it, and only of those that are certain", function()
		local linked = links_of({ amulet("item1", {
			rolled_mod("Adds 3 to 8 [Fire] Damage", 1, "", nil, nil, { { 1, 4 }, { 6, 9 } }),
			-- More than its range, by a catalyst.
			rolled_mod("48% increased [Cold] Damage", 3291658075, "", nil, { fractured = true }, { { 35, 40 } }),
			rolled_mod("Regenerate 2.5 Life per second", 2, "", nil, nil, { { 1.5, 3 } }),
			rolled_mod("-7 to Strength", 3, "", nil, nil, { { -10, 10 } }),
			-- The same on every item, a number that is not the rolled one, a sign that the site does
			-- not tell, since it has no such stat, and one without a hash.
			rolled_mod("Take 100 Fire Damage when you Ignite an Enemy", 4, "", nil, nil, { { 100, 100 } }),
			rolled_mod("3% increased Attack Speed per 20 Dexterity", 5, "", nil, nil, { { 1, 3 } }),
			rolled_mod("5% reduced Light Radius", 6, "", nil, nil, { { -10, -5 } }),
			{ description = "+5 to Strength" },
		}) })
		assert.are.same({ type = "and", filters = {
			{ id = "explicit.stat_1", value = { min = 5.5, max = 5.5 } },
			{ id = "explicit.stat_3291658075", value = { min = 48, max = 48 } },
			{ id = "explicit.stat_2", value = { min = 2.5, max = 2.5 } },
			{ id = "explicit.stat_3", value = { min = -7, max = -7 } },
		} }, linked.item1.stats[3])
	end)

	it("has the sign that the value has in the site's words for the stat, whatever that of its range", function()
		-- Each line, its stat, and the value in the words of the site.
		local mods = {
			-- "#% reduced Flask Charges used", "#% less minimum Physical Attack Damage"
			{ "12% reduced [Flask] Charges used", "644456512", 12 },
			{ "35% less minimum Physical Attack Damage", "2423248184", 35 },
			-- "#% reduced Charm Charges used"
			{ "30% increased Charm Charges used", "1570770415", -30 },
			-- "#% increased maximum Mana", "#% increased Light Radius", "Minions Revive #% faster"
			{ "20% reduced maximum Mana", "2748665614", -20 },
			{ "15% [Increased|increased] Light Radius", "1263695895", 15 },
			{ "Minions Revive 40% slower", "2639966148", -40 },
		}
		local expected = tablex.imap(function(mod)
			return { id = "explicit.stat_" .. mod[2], value = { min = mod[3], max = mod[3] } }
		end, mods)
		local function item_with(id, range)
			return amulet(id, tablex.imap(function(mod)
				return rolled_mod(mod[1], mod[2], "", nil, nil, { range })
			end, mods))
		end
		local linked = links_of({
			item_with("above", { 10, 50 }), item_with("below", { -50, -10 }), item_with("across", { -50, 50 }),
		})
		for _, id in ipairs({ "above", "below", "across" }) do
			assert.are.same({ type = "and", filters = expected }, linked[id].stats[3])
		end
	end)

	it("leaves out a stat that more than one mod of a kind has, since the site adds them up", function()
		local listing = amulet("item1", {
			rolled_mod("+20 to maximum Life", 1, "", nil, nil, { { 10, 30 } }),
			fire_skills(3),
			rolled_mod("+35 to maximum Life", 1, "", nil, nil, { { 30, 40 } }),
			-- The other mod with the stat may be one without a certain value.
			rolled_mod("+12 to Spirit", 2, "", nil, nil, { { 10, 15 } }),
			rolled_mod("+5 to Spirit", 2, "", nil, nil, { { 5, 5 } }),
		})
		-- The site keeps the implicit mods apart from the explicit ones.
		local implicit = rolled_mod("+15 to maximum Life", 1, nil, nil, nil, { { 10, 20 } })
		implicit.hash = "stat.implicit.stat_1"
		listing.item.implicitMods = { implicit }
		assert.are.same({ type = "and", filters = {
			{ id = "implicit.stat_1", value = { min = 15, max = 15 } },
			{ id = "explicit.stat_599749213", value = { min = 3, max = 3 } },
		} }, links_of({ listing }).item1.stats[3])
	end)

	it("tells apart two items that a seller has for the same price", function()
		local low, high = amulet("low", { fire_skills(1) }), amulet("high", { fire_skills(4) })
		low.listing.account.name, high.listing.account.name = "Seller of low", "Seller of low"
		local box = trade_site.handmade_box({ low, high })
		local output = output_of(search_all({ { box, fields = fireflower } })[1])
		local values = tablex.imap(function(listing)
			local _, linked = trade_site.linked(listing.url)
			return linked.stats[3].filters[1].value.min
		end, output.listings)
		table.sort(values)
		assert.are.same({ 1, 4 }, values)
	end)
end)
