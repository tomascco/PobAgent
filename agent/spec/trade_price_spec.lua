local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local answer, recorded, recorded_box = trade_site.answer, trade_site.recorded, trade_site.recorded_box
local search_all, output_of = trade_site.search_all, trade_site.output_of
local assert_near = support.assert_near

after_each(support.clean_up)

-- A search that finds one listing per price, `{ amount, currency }`, in a league of the
-- recorded rates. `rates` are the answers to the requests for them, the recorded ones
-- unless given. The gain is higher for the first listings.
local function box_with(prices, rates)
	local listings = {}
	for index, price in ipairs(prices) do
		listings[index] = trade_site.listing("item" .. index, {
			explicitMods = { { description = "+" .. 100 - 10 * index .. " to maximum Life" } },
		}, { amount = price[1], currency = price[2] })
	end
	local answers = { recorded("leagues"), trade_site.found(trade_site.ids(#prices), 50), trade_site.fetched(listings) }
	return trade_site.sandbox(tablex.insertvalues(answers,
		rates or { recorded("currency-names"), recorded("exchange-rates") }))
end

local function assert_prices(expected, prices)
	assert.is_table(prices)
	for _, currency in ipairs({ "exalted", "chaos", "divine" }) do
		assert_near(expected[currency], prices[currency], currency)
	end
end

local function assert_not_converted(listing)
	assert.is_nil(listing.prices)
	assert.is_nil(listing.gainPer)
end

local league = "Conquerors of Wraeclast"
local exalted, chaos, divine = "Metadata/Items/Currency/CurrencyAddModToRare",
	"Metadata/Items/Currency/CurrencyRerollRare", "Metadata/Items/Currency/CurrencyModValues"

-- The answer with the rates of only those markets of the league, each given as two
-- currencies and how many of the first are traded for how many of the second.
local function rates_of(markets)
	return answer({ markets = setmetatable(tablex.imap(function(market)
		local first, second, first_amount, second_amount = unpack(market)
		return {
			league = league,
			market_pair = { first, second },
			lowest_ratio = { [first] = first_amount, [second] = second_amount },
			highest_stock = { [first] = 50, [second] = 50 },
		}
	end, markets), { __jsontype = "array" }) })
end

-- In the recorded rates of Conquerors of Wraeclast, one divine is 24 chaos or 400 exalted.
describe("the price of a listing", function()
	it("is given in exalted, chaos and divine, with the gain per orb of each", function()
		local box = box_with({ { 200, "exalted" }, { 1, "chaos" }, { 1.5, "divine" }, { 2, "perfect-chaos-orb" } })
		local output = trade_site.search(box)
		local expected = {
			{ exalted = 200, chaos = 12, divine = 0.5 },
			{ exalted = 400 / 24, chaos = 1, divine = 1 / 24 },
			{ exalted = 600, chaos = 36, divine = 1.5 },
			{ exalted = 800, chaos = 48, divine = 2 },
		}
		assert.is_nil(output.priceWarnings)
		for index, listing in ipairs(output.listings) do
			assert.are.equal("Seller of item" .. index, listing.seller)
			assert_prices(expected[index], listing.prices)
			assert_prices(tablex.map(function(amount)
				return listing.gainPercent / amount
			end, expected[index]), listing.gainPer)
		end
		assert.are.same({ amount = 200, currency = "exalted" }, output.listings[1].price)
		assert.are.same({ amount = 2, currency = "perfect-chaos-orb" }, output.listings[4].price)
	end)

	it("is converted for the listings of a real search", function()
		local output = output_of(search_all({ { recorded_box("weapon"), fields = '"slot": "Weapon 1"' } })[1])
		local expected = {
			["125 perfect-chaos-orb"] = { exalted = 50000, chaos = 3000, divine = 125 },
			["10 chaos"] = { exalted = 4000 / 24, chaos = 10, divine = 10 / 24 },
			["3 divine"] = { exalted = 1200, chaos = 72, divine = 3 },
		}
		for _, listing in ipairs(output.listings) do
			assert.is_table(listing.prices)
			local listed = listing.price.amount .. " " .. listing.price.currency
			if expected[listed] then
				assert_prices(expected[listed], listing.prices)
				expected[listed] = nil
			end
		end
		assert.are.same({}, expected)
		assert.is_nil(output.priceWarnings)
	end)

	it("stays as listed when its currency has no rate, and the output says so once", function()
		local output = trade_site.search(box_with({ { 1, "chaos" }, { 3, "odd-orb" }, { 5, "odd-orb" } }))
		assert.are.same({ "there is no exchange rate for 'odd-orb' in the league '" .. league .. "'" },
			output.priceWarnings)
		assert.is_truthy(output.listings[1].prices)
		for index = 2, 3 do
			assert_not_converted(output.listings[index])
		end
		assert.are.same({ amount = 5, currency = "odd-orb" }, output.listings[3].price)
	end)

	it("lacks only the currency that has no rate", function()
		local prices = { { 2, "divine" }, { 1, "exalted" }, { 10, "chaos" } }
		local results = search_all({
			{ box_with(prices, { recorded("currency-names"), rates_of({ { chaos, divine, 20, 1 } }) }) },
			{ box_with(prices, { recorded("currency-names"), rates_of({ { divine, exalted, 1, 100 } }) }) },
		})
		local no_exalted, no_chaos = output_of(results[1]), output_of(results[2])

		assert.are.same({ "there is no exchange rate for 'exalted' in the league '" .. league .. "'" },
			no_exalted.priceWarnings)
		assert_prices({ chaos = 40, divine = 2 }, no_exalted.listings[1].prices)
		assert_prices({ chaos = 10, divine = 0.5 }, no_exalted.listings[3].prices)
		local gain = no_exalted.listings[1].gainPercent
		assert_prices({ chaos = gain / 40, divine = gain / 2 }, no_exalted.listings[1].gainPer)
		assert_not_converted(no_exalted.listings[2])

		assert.are.same({ "there is no exchange rate for 'chaos' in the league '" .. league .. "'" },
			no_chaos.priceWarnings)
		assert_prices({ exalted = 200, divine = 2 }, no_chaos.listings[1].prices)
		assert_prices({ exalted = 1, divine = 0.01 }, no_chaos.listings[2].prices)
		assert_not_converted(no_chaos.listings[3])
	end)
end)

describe("the exchange rates", function()
	it("are asked for as PoB does, after the listings and without the token", function()
		local box = box_with({ { 1, "chaos" } })
		local started = os.time()
		trade_site.search(box)
		local requests = box.curl.requests()
		assert.are.equal(5, #requests)
		assert.are.equal("https://www.pathofexile.com/api/trade2/data/static", requests[4].options.url)
		-- The last full hour before the current one.
		local hour = tonumber(requests[5].options.url:match("^https://web%.poecdn%.com/api/currency%-exchange/poe2/(%d+)$"))
		assert.are.equal(0, hour % 3600)
		assert.is_true(hour > started - 2 * 3600 and hour <= os.time() - 3600)
		for index = 4, 5 do
			assert.is_nil(requests[index].configuration:find("Authorization", 1, true))
			assert.is_nil(requests[index].configuration:find(trade_site.access_token, 1, true))
		end
	end)

	it("are not asked for when there is no listing", function()
		local nothing = trade_site.found({}, 0)
		local box = trade_site.sandbox({ recorded("leagues"), nothing, nothing, nothing, nothing, nothing })
		assert.is_nil(trade_site.search(box).priceWarnings)
		assert.are.equal(6, #box.curl.requests())
	end)

	it("do not fail the search when they cannot be had, and the output says why", function()
		local names = recorded("currency-names")
		local cases = {
			{ { { exit = 6 } }, "data/static: curl failed with exit code 6: could not resolve the host" },
			{ { answer("<html>Down</html>", 503) }, "data/static: Response code: 503" },
			{ { answer("<html>Hello</html>") }, "data/static: Could not decode" },
			{ { names, { exit = 28 } }, "currency%-exchange/poe2/%d+: curl failed with exit code 28: timed out" },
			{ { names, answer("{}", 404) }, "currency%-exchange/poe2/%d+: Response code: 404" },
			{ { names, answer("<html>Hello</html>") }, "currency%-exchange/poe2/%d+: Malformed" },
			{ { names, answer({ error = { message = "Too early" } }) }, "currency%-exchange/poe2/%d+: CX error: Too early" },
			{ { names, answer("3") }, "currency%-exchange/poe2/%d+: " },
			{ { names, answer("{}") }, "currency%-exchange/poe2/%d+: Failed to process" },
			{ { names, rates_of({}) }, "^there are no exchange rates for the league '" .. league .. "'$" },
		}
		local runs = {}
		for index, case in ipairs(cases) do
			runs[index] = { box_with({ { 1, "chaos" }, { 2, "divine" } }, case[1]) }
		end
		for index, result in ipairs(search_all(runs)) do
			local output = output_of(result)
			assert.are.equal(1, #output.priceWarnings)
			assert.is_truthy(output.priceWarnings[1]:find(cases[index][2]), output.priceWarnings[1])
			assert.are.equal(2, #output.listings)
			for _, listing in ipairs(output.listings) do
				assert.is_number(listing.gainPercent)
				assert_not_converted(listing)
			end
			assert.are.same({ amount = 1, currency = "chaos" }, output.listings[1].price)
		end
	end)

	it("are recorded with the other responses", function()
		local box = box_with({ { 1, "chaos" } })
		box.env.POB_AGENT_RECORD_DIR = box.folder .. "/record"
		trade_site.search(box)
		for name, file in pairs({ ["currency-names"] = "004", ["exchange-rates"] = "005" }) do
			assert.are.equal(recorded(name).response, support.read(box.folder .. "/record/" .. file .. "-" .. name .. ".http"))
		end
	end)

	it("do not hide a Ctrl-C while they are downloaded", function()
		local box = box_with({ { 1, "chaos" } }, { { exit = 130 } })
		support.write(box.folder .. "/curl/4.before", support.interrupt)
		local result = search_all({ { box } })[1]
		assert.are_not.equal(0, result.code)
		assert.are.equal("", result.stdout)
		assert.is_truthy(result.stderr:find("interrupted", 1, true), result.stderr)
	end)
end)
