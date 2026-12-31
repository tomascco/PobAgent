local dkjson = require("dkjson")
local dir = require("pl.dir")
local path = require("pl.path")
local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local decode, error_of, assert_near = support.decode, support.error_of, support.assert_near
local access_token, refresh_token = trade_site.access_token, trade_site.refresh_token
local answer, leagues, recorded_box = trade_site.answer, trade_site.leagues, trade_site.recorded_box
local ids, found, listing, fetched = trade_site.ids, trade_site.found, trade_site.listing, trade_site.fetched
local found_part, rolled_mod = trade_site.found_part, trade_site.rolled_mod
local sandbox, search_all, search = trade_site.sandbox, trade_site.search_all, trade_site.search
local output_of, paths = trade_site.output_of, trade_site.paths

after_each(support.clean_up)

local search_path = "api/trade2/search/poe2/Rise%20of%20Tests"

-- The counts of a search whose listings all fit the slot. The list is complete unless
-- `complete` is false.
local function assert_counts(found_count, fetched_count, counts, complete)
	assert.are.same({
		found = found_count, fetched = fetched_count, complete = complete ~= false, dropped = { unparsed = 0, wrongSlot = 0 },
	}, counts)
end

describe("pob-agent trade", function()
	it("prints the league, the link to the search, the counts and the listings", function()
		local box = sandbox({ leagues, found(ids(12), 240), fetched({ "item2", "item1", unpack(ids(10), 3) }) })
		local output = search(box)
		assert.are.equal("gui-build", output.build.name)
		assert.are.equal("Ring 1", output.slot)
		assert.are.equal("mainSkill", output.fullDpsSource)
		assert.are.equal("Rise of Tests", output.league)
		assert.are.equal("https://www.pathofexile.com/trade2/search/poe2/Rise%20of%20Tests/Query1", output.url)
		assert_counts(240, 10, output.counts)
		assert.are.equal(10, #output.listings)
		for index, item in ipairs(output.listings) do
			assert.are.equal("Seller of item" .. index, item.seller)
		end
		local first = output.listings[1]
		assert.is_number(first.gainPercent)
		assert.is_truthy(first.changes[1])
		assert.is_string(first.url)
		first.gainPercent, first.changes, first.url = nil, nil, nil
		assert.are.same({
			item = table.concat({
				"Rarity: Rare", "Doom Loop", "Sapphire Ring", "Item Level: 80", "Implicits: 1",
				"+25% to Cold Resistance", "+50 to maximum Life",
			}, "\n"),
			price = { amount = 1.5, currency = "divine" },
			seller = "Seller of item1",
		}, first)

		assert.are.same({
			"api/trade2/data/leagues",
			search_path,
			"api/trade2/fetch/" .. table.concat(ids(10), ",") .. "?query=Query1",
			-- For the exchange rates, which this site does not give.
			"api/trade2/data/static",
		}, paths(box))
		local requests = box.curl.requests()
		local sent = decode(requests[2].options["data-raw"])
		assert.are.same({ ["statgroup.0"] = "desc" }, sent.sort)
		assert.are.equal("accessory.ring", sent.query.filters.type_filters.filters.category.option)
		for index = 1, 3 do
			local request = requests[index]
			assert.is_truthy(request.configuration:find('"Authorization: Bearer ' .. access_token .. '"', 1, true))
			assert.is_truthy(request.options["user-agent"]:match("^Path of Building/"))
		end
	end)

	it("reads the recorded responses of the real site", function()
		local function listing_of(output, name)
			for _, listing_found in ipairs(output.listings) do
				if listing_found.item:find(name, 1, true) then
					return listing_found
				end
			end
			error("no listing of" .. name)
		end
		local results = search_all({
			{ recorded_box("ring") },
			{ recorded_box("weapon"), fields = '"slot": "Weapon 1"' },
			{ recorded_box("corrupted-ring"), fields = '"requiredMods": [{"tradeId": "enchant.stat_2923486259"}]' },
		})
		local ring, weapon, corrupted = output_of(results[1]), output_of(results[2]), output_of(results[3])
		for _, output in ipairs({ ring, weapon, corrupted }) do
			assert.are.equal("Conquerors of Wraeclast", output.league)
			assert.are.equal(10, output.counts.fetched)
			for _, listing_found in ipairs(output.listings) do
				assert.is_truthy(listing_found.seller:match("^Seller%d+#0000$"))
				assert.is_truthy(listing_found.price.amount > 0)
			end
		end
		assert.are.equal(2000, ring.counts.found)
		assert.are.same({ false, false, true },
			{ ring.counts.complete, weapon.counts.complete, corrupted.counts.complete })
		assert.are.same({ amount = 625, currency = "divine" }, listing_of(ring, "\nArmageddon Band\nGold Ring\n").price)
		assert.are.equal("Weapon 1", weapon.slot)
		assert.are.same({ amount = 125, currency = "perfect-chaos-orb" },
			listing_of(weapon, "\nDemon Barb\nDueling Wand\n").price)
		for _, listing_found in ipairs(corrupted.listings) do
			assert.is_truthy(listing_found.item:find("Corrupted$"))
		end
	end)

	it("searches the league the request names and lists the valid ones when it does not exist", function()
		local named = sandbox({ leagues, found(ids(12)), fetched(ids(10)) })
		local unknown, other_game = sandbox({ leagues }), sandbox({ leagues })
		local results = search_all({
			{ named, fields = '"league": "Standard"' },
			{ unknown, fields = '"league": "Nowhere"' },
			{ other_game, fields = '"league": "Old League"' },
		})
		assert.are.equal("Standard", output_of(results[1]).league)
		assert.are.equal("api/trade2/search/poe2/Standard", paths(named)[2])
		for index, name in ipairs({ "Nowhere", "Old League" }) do
			local err = error_of(results[index + 1])
			assert.are.equal("invalid_request", err.code)
			assert.are.equal("unknown 'league' '" .. name .. "'; leagues: Rise of Tests, Standard"
				.. "; see `pob-agent trade --help`", err.message)
		end
		assert.are.equal(1, #paths(unknown))
	end)

	it("returns up to the limit, asking for at most 10 listings at a time", function()
		local all = ids(100)
		local many = sandbox({ leagues, found(all, 900), fetched({ unpack(all, 1, 10) }),
			fetched({ unpack(all, 11, 20) }), fetched({ unpack(all, 21, 25) }) })
		local one = sandbox({ leagues, found(all, 900), fetched(ids(1)) })
		local results = search_all({ { many, fields = '"limit": 25' }, { one, fields = '"limit": 1' } })

		local output = output_of(results[1])
		assert_counts(900, 25, output.counts)
		for index = 1, 25 do
			assert.are.equal("Seller of item" .. index, output.listings[index].seller)
		end
		assert.are.equal("api/trade2/fetch/item21,item22,item23,item24,item25?query=Query1", paths(many)[5])

		assert.are.equal(1, #output_of(results[2]).listings)
		assert.are.equal("api/trade2/fetch/item1?query=Query1", paths(one)[3])
	end)

	-- The minimum weight in the query of each search.
	local function minimums(box)
		local list = {}
		for _, request in ipairs(box.curl.requests()) do
			if request.options["data-raw"] then
				list[#list + 1] = decode(request.options["data-raw"]).query.stats[1].value.min
			end
		end
		return list
	end

	it("lowers the minimum weight and searches again when it finds too few", function()
		local box = sandbox({ leagues, found(ids(3), nil, "First"), found(ids(20), nil, "Second"), fetched(ids(10)) })
		local output = search(box)
		local sent = minimums(box)
		assert.are.equal(2, #sent)
		assert_near(sent[1] / 2, sent[2])
		assert_counts(20, 10, output.counts)
		assert.is_truthy(output.url:find("/Second$"), output.url)
	end)

	-- The listings with those weights in the query, by the id "<prefix><weight>".
	local function weighing(prefix, weights)
		return tablex.imap(function(weight)
			return listing(prefix .. weight, { pseudoMods = { { description = "Sum: " .. weight } } })
		end, weights)
	end

	local function ids_of(listings)
		return tablex.imap(function(item)
			return item.id
		end, listings)
	end

	local function sorted_sellers(output)
		local sellers = tablex.imap(function(item)
			return (item.seller:gsub("^Seller of ", ""))
		end, output.listings)
		table.sort(sellers)
		return sellers
	end

	it("raises the minimum weight while the site says that the list is incomplete, whatever it counts", function()
		local first, second = weighing("a", { 900, 400 }), weighing("b", { 1200 })
		local box = sandbox({ leagues, found_part(ids_of(first), 700, "First"), fetched(first),
			found_part(ids_of(second), 2000, "Second"), fetched(second),
			found(ids(40, "best"), nil, "Third"), fetched(ids(10, "best")) })
		local output = search(box)
		local sent = minimums(box)
		assert.are.equal(3, #sent)
		-- Halfway to the best listing of each answer.
		assert_near((sent[1] + 900) / 2, sent[2])
		assert_near((sent[2] + 1200) / 2, sent[3])
		assert_counts(40, 10, output.counts)
		assert.are.equal("Seller of best1", output.listings[1].seller)
		assert.is_truthy(output.url:find("/Third$"), output.url)
	end)

	it("takes a complete list of any size as it is", function()
		local box = sandbox({ leagues, found(ids(50), 10000), fetched(ids(10)) })
		assert_counts(10000, 10, search(box).counts)
		assert.are.equal(1, #minimums(box))
	end)

	it("does not go back to a minimum that is known to be incomplete", function()
		local part = weighing("a", { 900 })
		local raised = sandbox({ leagues, found_part(ids_of(part), 2000), fetched(part), found(ids(3), nil, "Second"),
			found_part(ids_of(part), 2000), found(ids(12), nil, "Fourth"), fetched(ids(10)) })
		local lowered = sandbox({ leagues, found(ids(3)), found_part(ids_of(part), 2000), found(ids(12)),
			fetched(ids(10)) })
		local results = search_all({ { raised }, { lowered } })

		local sent = minimums(raised)
		assert.are.equal(4, #sent)
		assert_near((sent[1] + sent[2]) / 2, sent[3])
		assert_near((sent[3] + sent[2]) / 2, sent[4])
		assert_counts(12, 10, output_of(results[1]).counts)

		sent = minimums(lowered)
		assert.are.equal(3, #sent)
		assert_near(sent[1] / 2, sent[2])
		assert_near((sent[1] + sent[2]) / 2, sent[3])
		assert_counts(12, 10, output_of(results[2]).counts)
	end)

	it("stops after 5 searches with the best listings of all of them, each one once", function()
		local first = weighing("a", { 1000, 300 })
		local last = weighing("b", { 990, 980 })
		local box = sandbox({ leagues,
			found_part(ids_of(first), 2000, "First"), fetched(first),
			found_part({ "a1000" }, 2000, "Second"),
			found_part({ "a1000" }, 2000, "Third"),
			found_part({ "a1000" }, 2000, "Fourth"),
			found_part({ "a1000", "b990", "b980" }, 1999, "Fifth"), fetched(last) })
		local output = search(box, '"limit": 3')
		assert.are.equal(5, #minimums(box))
		assert.are.same({ "a1000", "b980", "b990" }, sorted_sellers(output))
		assert_counts(1999, 3, output.counts, false)
		assert.is_truthy(output.url:find("/Fifth$"), output.url)
	end)

	it("prefers what an earlier search found when it weighs more than what the last one did", function()
		local first, last = weighing("a", { 1000, 300 }), weighing("b", { 700, 600 })
		local part = found_part({ "a1000" }, 2000)
		local box = sandbox({ leagues, found_part(ids_of(first), 2000), fetched(first), part, part, part,
			found_part(ids_of(last), 2000, "Fifth"), fetched(last) })
		assert.are.same({ "a1000", "b700" }, sorted_sellers(search(box, '"limit": 2')))
	end)

	it("completes a list with too few with the best of the incomplete ones, and says so", function()
		local part, few = weighing("a", { 900, 500, 400 }), weighing("b", { 800 })
		local box = sandbox({ leagues, found_part(ids_of(part), 2000, "First"), fetched(part),
			found({ "a900", "b800" }, nil, "Second"), found({ "a900", "b800" }, nil, "Third"),
			found({ "a900", "b800" }, nil, "Fourth"), found({ "a900", "b800" }, nil, "Fifth"), fetched(few) })
		local output = search(box, '"limit": 3')
		assert.are.equal(5, #minimums(box))
		assert.are.same({ "a500", "a900", "b800" }, sorted_sellers(output))
		assert_counts(2, 3, output.counts, false)
		assert.is_truthy(output.url:find("/Fifth$"), output.url)
	end)

	it("links to the last search that has a listing of the output", function()
		local nothing = found({}, 0, "Empty")
		local box = sandbox({ leagues, found(ids(3), nil, "First"), nothing, nothing, nothing, nothing, fetched(ids(3)) })
		local output = search(box)
		assert_counts(3, 3, output.counts)
		assert.is_truthy(output.url:find("/First$"), output.url)
	end)

	it("links to the last search with a listing of the output, also when an earlier one had it too", function()
		local part, one = weighing("a", { 1000, 500 }), found({ "a1000" }, nil, "Complete")
		local again = found_part({ "a1000", "b480" }, 2000, "Again")
		local box = sandbox({ leagues, found_part(ids_of(part), 2000, "First"), fetched(part),
			one, again, again, found_part({ "a1000", "b480" }, 1999, "Last"), fetched(weighing("b", { 480 })) })
		local output = search(box, '"limit": 2')
		assert.are.same({ "a1000", "a500" }, sorted_sellers(output))
		assert_counts(1999, 2, output.counts, false)
		assert.is_truthy(output.url:find("/Last$"), output.url)
	end)

	it("never searches for a radius jewel from a minimum of zero", function()
		local nothing = found({}, 0)
		local box = sandbox({ leagues, nothing, nothing, nothing, nothing, nothing })
		search(box, '"slot": "Jewel 61419", "jewelType": "Radius"')
		local sent = minimums(box)
		assert.are.equal(5, #sent)
		for _, minimum in ipairs(sent) do
			assert.is_true(minimum > 0)
		end
	end)

	it("prints an empty list when nothing is found", function()
		local nothing = found({}, 0, "Empty")
		local output = search(sandbox({ leagues, nothing, nothing, nothing, nothing, nothing }))
		assert_counts(0, 0, output.counts)
		assert.are.same({}, output.listings)
		assert.is_truthy(output.url:find("/Empty$"), output.url)
	end)

	it("does not search again when it finds exactly as many as the limit", function()
		local box = sandbox({ leagues, found(ids(3)), fetched(ids(3)) })
		assert_counts(3, 3, search(box, '"limit": 3').counts)
		assert.are.equal(1, #minimums(box))
	end)

	it("takes the next listings in place of those gone since the search", function()
		local function gone_and(...)
			return answer('{"result": [null' .. table.concat(tablex.imap(function(id)
				return "," .. dkjson.encode(listing(id))
			end, { ... })) .. "]}")
		end
		local replaced = sandbox({ leagues, found(ids(5)), gone_and("item2"), fetched({ "item3" }) })
		local ran_out = sandbox({ leagues, found(ids(2)), gone_and("item2") })
		local all_gone = sandbox({ leagues, found_part(ids(2), 2000), gone_and(), found(ids(40, "best")),
			fetched({ "best1" }) })
		local results = search_all({
			{ replaced, fields = '"limit": 2' },
			{ ran_out, fields = '"limit": 2' },
			{ all_gone, fields = '"limit": 1' },
		})
		local function sellers(result)
			return tablex.imap(function(item)
				return item.seller
			end, output_of(result).listings)
		end
		assert.are.same({ "Seller of item2", "Seller of item3" }, sellers(results[1]))
		assert.are.equal("api/trade2/fetch/item3?query=Query1", paths(replaced)[4])
		assert.are.same({ "Seller of item2" }, sellers(results[2]))
		assert_counts(2, 1, output_of(results[2]).counts)
		assert.are.same({ "Seller of best1" }, sellers(results[3]))
		-- With no listing to tell how far to go, the minimum still rises.
		local sent = minimums(all_gone)
		assert.is_true(sent[2] > sent[1])
	end)
end)

describe("the link of a listing", function()
	-- The query of the only search sent.
	local function sent_query(box)
		return decode(box.curl.requests()[2].options["data-raw"]).query
	end

	-- The output of a search that finds the listings and no other, with no request but the
	-- leagues, the search, the fetch and the names of the currencies.
	local function search_for(listings, fields)
		local box = trade_site.handmade_box(listings)
		local output = search(box, fields)
		assert.are.equal(4, #paths(box))
		assert.is_truthy(output.url:find("/Query1$"), output.url)
		return trade_site.by_seller(output), sent_query(box)
	end

	it("has the query of the search with the seller, the price and the rolls in place of the weights", function()
		local function ring(id, life, price)
			return listing(id, { explicitMods = {
				rolled_mod("+" .. life .. " to maximum Life", 3299347043, "", nil, nil, { { 40, 90 } }),
			} }, price)
		end
		local listings, query = search_for({
			ring("item1", 50), ring("item2", 77, { amount = 3, currency = "chaos" }),
		}, '"maxPrice": 5, "maxPriceType": "divine", "maxLevel": 80, "includeCorrupted": false, '
			.. '"requiredMods": [{"tradeId": "explicit.stat_3299347043", "value": 40}], '
			.. '"blockedMods": [{"tradeId": "explicit.stat_4080418644"}]')
		assert.are.same({ price = { option = "divine", max = 5 } }, query.filters.trade_filters.filters)
		assert.are.equal("weight", query.stats[1].type)
		for id, rolled in pairs({
			item1 = { life = 50, price = { option = "divine", min = 1.5, max = 1.5 } },
			item2 = { life = 77, price = { option = "chaos", min = 3, max = 3 } },
		}) do
			local league, linked = trade_site.linked(listings[id].url)
			assert.are.equal("Rise%20of%20Tests", league)
			local expected = tablex.deepcopy(query)
			expected.filters.trade_filters.filters = { account = { input = "Seller of " .. id }, price = rolled.price }
			expected.stats = {
				{ type = "and", filters = { { id = "explicit.stat_3299347043", value = { min = 40 } } } },
				{ type = "not", filters = { { id = "explicit.stat_4080418644" } } },
				{ type = "and", filters = {
					{ id = "explicit.stat_3299347043", value = { min = rolled.life, max = rolled.life } },
				} },
			}
			assert.are.same(expected, linked)
		end
	end)

	it("has the seller and the price of an item whose mods cannot be told for certain", function()
		-- The mods of these have no hash.
		local jewel = { name = "Heart of the Well", typeLine = "Diamond", rarity = "Unique" }
		local listings, query = search_for({ listing("item1", jewel) },
			'"slot": "Jewel 61419", "special": {"itemName": "Heart of the Well"}')
		assert.is_nil(query.filters)
		local _, linked = trade_site.linked(listings.item1.url)
		assert.are.same({
			name = "Heart of the Well", type = "Diamond", status = query.status,
			filters = { trade_filters = { filters = {
				account = { input = "Seller of item1" }, price = { option = "divine", min = 1.5, max = 1.5 },
			} } },
			stats = { { type = "and", filters = {} }, { type = "not", filters = {} } },
		}, linked)
	end)

	it("has what the jewel rolled, of a common one and of a special one", function()
		local function jewel_with(item)
			item.implicitMods = {}
			item.explicitMods = { rolled_mod("12% increased Cast Speed", 2891184298, "", nil, nil, { { 8, 15 } }) }
			return { listing("item1", item) }
		end
		for fields, item in pairs({
			['"jewelType": "Base"'] = { typeLine = "Sapphire" },
			['"special": {"itemName": "Heart of the Well"}'] = {
				name = "Heart of the Well", typeLine = "Diamond", rarity = "Unique",
			},
		}) do
			local listings, query = search_for(jewel_with(item), '"slot": "Jewel 61419", ' .. fields)
			local _, linked = trade_site.linked(listings.item1.url)
			assert.are.equal(query.name, linked.name)
			assert.are.same(query.filters and query.filters.type_filters, linked.filters.type_filters)
			assert.are.same({ { type = "and", filters = {} }, { type = "not", filters = {} }, { type = "and", filters = {
				{ id = "explicit.stat_2891184298", value = { min = 12, max = 12 } },
			} } }, linked.stats)
		end
	end)

	-- The first two of these take more than one search each.
	it("has what the items in the recorded responses of the real site rolled", function()
		local results = search_all({
			{ recorded_box("ring") },
			{ recorded_box("weapon"), fields = '"slot": "Weapon 1"' },
			{ recorded_box("corrupted-ring"), fields = '"requiredMods": [{"tradeId": "enchant.stat_2923486259"}]' },
		})
		for index, expected in ipairs({
			{ name = "Armageddon Band", seller = "Seller1#0000", amount = 625, currency = "divine", required = {}, rolls = {
				{ "implicit.stat_3917489142", 15 }, { "explicit.stat_2974417149", 39 }, { "explicit.stat_3291658075", 48 },
				{ "explicit.stat_2891184298", 20 }, { "explicit.stat_2901986750", 19 }, { "explicit.stat_3372524247", 37 },
				{ "explicit.stat_1321054058", 12 },
			} },
			-- Without the levels of its skills, which are the same on every item with that mod.
			{ name = "Demon Barb", seller = "Seller12#0000", amount = 125, currency = "perfect-chaos-orb",
				required = {}, rolls = {
				{ "explicit.stat_737908626", 67 }, { "explicit.stat_3278136794", 22 }, { "explicit.stat_586295982", 41 },
				{ "explicit.stat_789117908", 52 }, { "explicit.stat_1158842087", 11 }, { "explicit.stat_2891184298", 27 },
			} },
			{ name = "Kraken Eye", seller = "Seller22#0000", amount = 10, currency = "divine",
				required = { { id = "enchant.stat_2923486259" } }, rolls = {
				{ "implicit.stat_2901986750", 9 }, { "explicit.stat_4067062424", 28 }, { "explicit.stat_736967255", 38 },
				{ "explicit.stat_1050105434", 153 }, { "explicit.stat_328541901", 33 }, { "explicit.stat_2901986750", 16 },
				{ "explicit.stat_3372524247", 31 },
			} },
		}) do
			local listings = output_of(results[index]).listings
			local item = listings[tablex.find_if(listings, function(entry)
				return entry.item:find(expected.name, 1, true) ~= nil
			end)]
			local _, linked = trade_site.linked(item.url)
			assert.are.same({
				account = { input = expected.seller },
				price = { option = expected.currency, min = expected.amount, max = expected.amount },
			}, linked.filters.trade_filters.filters)
			assert.are.same({
				{ type = "and", filters = expected.required },
				{ type = "not", filters = {} },
				{ type = "and", filters = tablex.imap(function(roll)
					return { id = roll[1], value = { min = roll[2], max = roll[2] } }
				end, expected.rolls) },
			}, linked.stats)
		end
	end)
end)

describe("the limits of the trade site", function()
	it("make the search wait for the time the site gives after a 429 and try again", function()
		-- HTTP/2 answers have their headers in lower case.
		local refused = answer({ error = { code = 3, message = "Rate limit exceeded" } }, 429, { "retry-after: 3" })
		local on_search = sandbox({ leagues, refused, found(ids(12)), fetched(ids(10)) })
		local on_leagues = sandbox({ refused, leagues, found(ids(12)), fetched(ids(10)) })
		on_search.env.LUA_INIT, on_leagues.env.LUA_INIT = trade_site.steady_clock, trade_site.steady_clock
		local results = search_all({ { on_search }, { on_leagues } })
		for index, box in ipairs({ on_search, on_leagues }) do
			assert.are.equal(10, output_of(results[index]).counts.fetched)
			assert.is_truthy(results[index].stderr:find("Waiting 3 s", 1, true), results[index].stderr)
			local refused_at = index == 1 and 2 or 1
			assert.are.equal(paths(box)[refused_at], paths(box)[refused_at + 1])
			assert.is_true(box.sent_at(refused_at + 1) - box.sent_at(refused_at) >= 2.9)
		end
	end)

	it("make the search wait before the site refuses a request", function()
		-- Two requests every 2 seconds, of which PoB leaves one for the browser.
		local limits = { "x-rate-limit-policy: trade-search-request-limit", "x-rate-limit-rules: Account",
			"x-rate-limit-account: 2:2:60", "x-rate-limit-account-state: 1:2:0" }
		local few = answer({ id = "First", total = 1, result = { "item1" } }, 200, limits)
		local box = sandbox({ leagues, few, found(ids(12)), fetched(ids(10)) })
		box.env.LUA_INIT = trade_site.steady_clock
		local output, stderr = search(box)
		assert.are.equal(12, output.counts.found)
		assert.is_truthy(stderr:find("Waiting 3 s", 1, true), stderr)
		assert.is_true(box.sent_at(3) - box.sent_at(2) >= 2)
	end)
end)

describe("the session of the search", function()
	local renewed = answer({ access_token = "second-access", refresh_token = "second-refresh", expires_in = 36000 })

	it("is renewed first when it has expired", function()
		local box = sandbox({ renewed, leagues, found(ids(12)), fetched(ids(10)) }, -10)
		assert.are.equal(10, search(box).counts.fetched)
		assert.are.equal("oauth/token", paths(box)[1])
		for index = 2, 4 do
			local configuration = box.curl.requests()[index].configuration
			assert.is_truthy(configuration:find('"Authorization: Bearer second-access"', 1, true), configuration)
		end
	end)

	it("needs a login when there is none, its renewal is refused or the site refuses it", function()
		local none = sandbox({}, false)
		local results = search_all({
			{ none },
			{ sandbox({ answer({ error = "invalid_grant" }, 400) }, -10) },
			{ sandbox({ leagues, answer({ error = "invalid_token" }, 401) }) },
		})
		for _, result in ipairs(results) do
			local err = error_of(result)
			assert.are.equal("login_required", err.code)
			assert.is_truthy(err.message:find("pob-agent login", 1, true), err.message)
		end
		assert.are.same({}, paths(none))
	end)
end)

describe("a failure of the search", function()
	it("has a code for the network, for the site and for an answer that is not the expected one", function()
		local cases = {
			{ { { exit = 6 } }, "network_failed", "could not resolve the host" },
			{ { leagues, { exit = 28 } }, "network_failed", "timed out" },
			{ { leagues, found(ids(12)), { exit = 7 } }, "network_failed", "could not connect" },
			{ { answer("<html>Down</html>", 503) }, "site_error", "503" },
			{ { leagues, answer({ error = { code = 2, message = "Query is too complex" } }, 400) },
				"site_error", "400 (Query is too complex)" },
			{ { leagues, answer({ error = { code = 1, message = "Strange" } }) }, "site_error", "Strange" },
			{ { answer("<html>Hello</html>") }, "invalid_response", "not valid JSON" },
			{ { leagues, answer("") }, "invalid_response", "not valid JSON" },
			{ { leagues, answer("[]") }, "invalid_response", "not a JSON object" },
			{ { leagues, answer("{}") }, "invalid_response", "cannot understand" },
			{ { answer({ result = { { id = "Old League", realm = "pc" } } }) }, "invalid_response", "no PoE2 league" },
			{ { leagues, found(ids(12)), answer({ result = { { id = "item1" } } }) }, "invalid_response",
				"cannot understand" },
		}
		local runs = {}
		for index, case in ipairs(cases) do
			runs[index] = { sandbox(case[1]) }
		end
		for index, result in ipairs(search_all(runs)) do
			local err = error_of(result)
			assert.are.equal(cases[index][2], err.code, err.message)
			assert.is_truthy(err.message:find(cases[index][3], 1, true), err.message)
			assert.are.equal(#cases[index][1], #runs[index][1].curl.requests())
		end
	end)

	it("gives up when the site keeps answering that there are too many requests", function()
		local refused = answer("{}", 429, { "Retry-After: 0" })
		local box = sandbox({ refused, refused, refused, refused, refused })
		box.env.LUA_INIT = trade_site.skip_waits
		assert.are.equal("rate_limited", error_of(search_all({ { box } })[1]).code)
		assert.are.equal(5, #paths(box))
	end)

	it("does not hide a Ctrl-C while curl runs", function()
		local box = sandbox({ { exit = 130 } })
		support.write(box.folder .. "/curl/1.before", support.interrupt)
		local result = search_all({ { box } })[1]
		assert.are_not.equal(0, result.code)
		assert.are.equal("", result.stdout)
		assert.is_truthy(result.stderr:find("interrupted", 1, true), result.stderr)
	end)

	it("does not show the token when the site repeats it", function()
		local box = sandbox({ leagues, answer({ error = { code = 1, message = "Bad token " .. access_token } }, 400) })
		assert.are.equal("site_error", error_of(search_all({ { box } })[1]).code)
	end)
end)

describe("the recorded responses", function()
	local function read_all(folder)
		local texts = {}
		for _, target in ipairs(dir.getfiles(folder)) do
			texts[path.basename(target)] = support.read(target)
		end
		return texts
	end

	local function sorted_names(texts)
		local names = tablex.keys(texts)
		table.sort(names)
		return names
	end

	it("have the status, the headers and the body of each response, without the session", function()
		local with_cookie = answer({ result = decode(leagues.response:match("{.*")).result, seen = access_token }, 200,
			{ "set-cookie: POESESSID=secret-cookie; path=/" })
		local renewed = answer({ access_token = access_token, refresh_token = refresh_token, expires_in = 36000 })
		local search_answer, fetch_answer = found(ids(12)), fetched(ids(10))
		local box = sandbox({ renewed, with_cookie, search_answer, fetch_answer }, -10)
		box.env.POB_AGENT_RECORD_DIR = box.folder .. "/new/record"
		search(box)

		local texts = read_all(box.folder .. "/new/record")
		assert.are.same({ "001-leagues.http", "002-search.http", "003-fetch.http" }, sorted_names(texts))
		assert.are.equal(search_answer.response, texts["002-search.http"])
		assert.are.equal(fetch_answer.response, texts["003-fetch.http"])
		assert.is_truthy(texts["001-leagues.http"]:find("^HTTP/2 200 \r\n"))
		for name, text in pairs(texts) do
			for _, secret in ipairs({ access_token, refresh_token, "secret-cookie", "Bearer" }) do
				assert.is_nil(text:find(secret, 1, true), name .. " has " .. secret)
			end
		end
	end)

	it("include the errors of the site and do not replace those of another search", function()
		local box = sandbox({ answer("<html>Down</html>", 503) })
		box.env.POB_AGENT_RECORD_DIR = box.folder .. "/record"
		support.mkdir(box.folder .. "/record")
		support.write(box.folder .. "/record/007-search.http", "kept")
		error_of(search_all({ { box } })[1])
		local texts = read_all(box.folder .. "/record")
		assert.are.equal("kept", texts["007-search.http"])
		assert.is_truthy(texts["008-leagues.http"]:find("<html>Down</html>", 1, true))
	end)

	it("go to a folder relative to where the command runs", function()
		local box = sandbox({ answer("<html>Down</html>", 503) })
		support.write(box.folder .. "/request.json", '{"slot": "Ring 1"}')
		box.env.POB_AGENT_RECORD_DIR = "record"
		support.run({ "trade", support.fixture, "--request", "request.json" }, { env = box.env, cwd = box.folder })
		assert.are.same({ "001-leagues.http" }, sorted_names(read_all(box.folder .. "/record")))
	end)

	it("are an error before any request when their folder cannot be made", function()
		local box = sandbox({ leagues })
		support.write(box.folder .. "/file", "")
		box.env.POB_AGENT_RECORD_DIR = box.folder .. "/file/record"
		assert.are.equal("record_failed", error_of(search_all({ { box } })[1]).code)
		assert.are.same({}, paths(box))
	end)
end)
