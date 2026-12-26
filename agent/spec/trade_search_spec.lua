local dkjson = require("dkjson")
local dir = require("pl.dir")
local path = require("pl.path")
local tablex = require("pl.tablex")
local support = require("support")
local decode, error_of, on_cleanup = support.decode, support.error_of, support.on_cleanup

local access_token = "access0123456789abcdef"
local refresh_token = "refresh0123456789abcdef"

after_each(support.clean_up)

-- One answer of the site: a table is written as JSON, a text goes as it is.
local function answer(body, status, headers)
	local lines = { "HTTP/2 " .. (status or 200) .. " ", "content-type: application/json" }
	for _, header in ipairs(headers or {}) do
		lines[#lines + 1] = header
	end
	return { response = table.concat(lines, "\r\n") .. "\r\n\r\n"
		.. (type(body) == "table" and dkjson.encode(body) or body) }
end

local leagues = answer({ result = {
	{ id = "Old League", realm = "pc", text = "Old League" },
	{ id = "Rise of Tests", realm = "poe2", text = "Rise of Tests" },
	{ id = "Standard", realm = "poe2", text = "Standard" },
} })

-- A response of the real site, recorded on 2026-12-26 without what identifies the sellers.
local function recorded(name)
	return { response = support.read(support.root .. "/agent/spec/fixtures/trade/" .. name .. ".http") }
end

-- The ids "<prefix>1" to "<prefix><count>".
local function ids(count, prefix)
	local list = {}
	for index = 1, count do
		list[index] = (prefix or "item") .. index
	end
	return list
end

-- The answer to a search that found the ids, or `total` when there are more.
local function found(list, total, id)
	return answer({ id = id or "Query1", total = total or #list,
		result = setmetatable(list, { __jsontype = "array" }) })
end

-- A listing as the site gives it, of a ring whose life is `life`.
local function listing(id, life)
	return {
		id = id,
		listing = {
			account = { name = "Seller of " .. id },
			price = { type = "~b/o", amount = 1.5, currency = "divine" },
		},
		item = {
			rarity = "Rare", name = "Doom Loop", typeLine = "Sapphire Ring", ilvl = 80,
			implicitMods = { { description = "+25% to [Resistances|Cold Resistance]" } },
			explicitMods = { { description = "+" .. (life or 50) .. " to maximum Life" } },
			pseudoMods = { { description = "Sum: 90.5" } },
		},
	}
end

-- The answer to a fetch of the ids.
local function fetched(list)
	local result = {}
	for index, id in ipairs(list) do
		result[index] = listing(id)
	end
	return answer({ result = result })
end

-- A home folder with a session that ends in that many seconds, or with none for false,
-- and a `curl` with the given answers.
local function sandbox(answers, seconds)
	local folder = support.temp_dir(on_cleanup)
	local config = folder .. "/home/.config/pob-agent"
	support.mkdir(config)
	if seconds ~= false then
		support.write(config .. "/token.json", dkjson.encode({
			accessToken = access_token,
			refreshToken = refresh_token,
			expiresAt = os.time() + (seconds or 3600),
		}))
	end
	for call, given in ipairs(answers) do
		answers[call] = tablex.merge(given, { before = "date +%s.%N >$call.time" }, true)
	end
	local curl = support.fake_curl(folder .. "/curl", answers)
	return {
		curl = curl,
		folder = folder,
		env = { HOME = folder .. "/home", PATH = curl.path },
		-- When a call to curl was made, in seconds.
		sent_at = function(call)
			return tonumber(support.read(folder .. "/curl/" .. call .. ".time"))
		end,
	}
end

-- Runs one search per case, `{ box, fields }`: `fields` is the rest of the request, as
-- JSON text, and may name another slot. No run may show the token.
local function search_all(cases)
	local runs = {}
	for index, case in ipairs(cases) do
		local request = case[1].folder .. "/request.json"
		local fields = case[2] or ""
		if not fields:find('"slot"', 1, true) then
			fields = '"slot": "Ring 1"' .. (fields ~= "" and ", " .. fields or "")
		end
		support.write(request, "{" .. fields .. "}")
		runs[index] = { { "trade", support.fixture, "--request", request }, { env = case[1].env } }
	end
	local results = support.run_all(runs)
	for index, result in ipairs(results) do
		support.assert_hidden({ access_token, refresh_token }, result, cases[index][1].curl.requests())
	end
	return results
end

local function output_of(result)
	assert.are.equal(0, result.code, result.stdout .. result.stderr)
	return decode(result.stdout)
end

-- The output of one search that must succeed, and what it wrote on standard error.
local function search(box, fields)
	local result = search_all({ { box, fields } })[1]
	return output_of(result), result.stderr
end

-- The addresses asked for, without the site's.
local function paths(box)
	local list = {}
	for index, request in ipairs(box.curl.requests()) do
		list[index] = request.options.url:gsub("^https://www%.pathofexile%.com/", "")
	end
	return list
end

local search_path = "api/trade2/search/poe2/Rise%20of%20Tests"

describe("pob-agent trade", function()
	it("prints the league, the link to the search, the counts and the listings in the site's order", function()
		local box = sandbox({ leagues, found(ids(12), 240), fetched({ "item2", "item1", unpack(ids(10), 3) }) })
		local output = search(box)
		assert.are.equal("gui-build", output.build.name)
		assert.are.equal("Ring 1", output.slot)
		assert.are.equal("mainSkill", output.fullDpsSource)
		assert.are.equal("Rise of Tests", output.league)
		assert.are.equal("https://www.pathofexile.com/trade2/search/poe2/Rise%20of%20Tests/Query1", output.url)
		assert.are.same({ found = 240, fetched = 10 }, output.counts)
		assert.are.equal(10, #output.listings)
		for index, item in ipairs(output.listings) do
			assert.are.equal("Seller of item" .. index, item.seller)
		end
		assert.are.same({
			item = table.concat({
				"Rarity: Rare", "Doom Loop", "Sapphire Ring", "Item Level: 80", "Implicits: 1",
				"+25% to Cold Resistance", "+50 to maximum Life",
			}, "\n"),
			price = { amount = 1.5, currency = "divine" },
			seller = "Seller of item1",
		}, output.listings[1])

		assert.are.same({
			"api/trade2/data/leagues",
			search_path,
			"api/trade2/fetch/" .. table.concat(ids(10), ",") .. "?query=Query1",
		}, paths(box))
		local requests = box.curl.requests()
		local sent = decode(requests[2].options["data-raw"])
		assert.are.same({ ["statgroup.0"] = "desc" }, sent.sort)
		assert.are.equal("accessory.ring", sent.query.filters.type_filters.filters.category.option)
		for _, request in ipairs(requests) do
			assert.is_truthy(request.configuration:find('"Authorization: Bearer ' .. access_token .. '"', 1, true))
			assert.is_truthy(request.options["user-agent"]:match("^Path of Building/"))
		end
	end)

	it("reads the recorded responses of the real site", function()
		local function real_box(name)
			return sandbox({ recorded("leagues"), recorded(name .. "-search"), recorded(name .. "-fetch") })
		end
		local results = search_all({
			{ real_box("ring") },
			{ real_box("weapon"), '"slot": "Weapon 1"' },
			{ real_box("corrupted-ring"), '"requiredMods": [{"tradeId": "enchant.stat_2923486259"}]' },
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
		assert.are.same({ amount = 625, currency = "divine" }, ring.listings[1].price)
		assert.is_truthy(ring.listings[1].item:find("\nArmageddon Band\nGold Ring\n", 1, true))
		assert.are.equal("Weapon 1", weapon.slot)
		assert.is_truthy(weapon.listings[1].item:find("\nAgony Gnarl\nSiphoning Wand\n", 1, true))
		assert.are.equal("perfect-chaos-orb", weapon.listings[3].price.currency)
		for _, listing_found in ipairs(corrupted.listings) do
			assert.is_truthy(listing_found.item:find("Corrupted$"))
		end
	end)

	it("searches the league the request names and lists the valid ones when it does not exist", function()
		local named = sandbox({ leagues, found(ids(12)), fetched(ids(10)) })
		local unknown, other_game = sandbox({ leagues }), sandbox({ leagues })
		local results = search_all({
			{ named, '"league": "Standard"' },
			{ unknown, '"league": "Nowhere"' },
			{ other_game, '"league": "Old League"' },
		})
		assert.are.equal("Standard", output_of(results[1]).league)
		assert.are.equal("api/trade2/search/poe2/Standard", paths(named)[2])
		for index, name in ipairs({ "Nowhere", "Old League" }) do
			local err = error_of(results[index + 1])
			assert.are.equal("invalid_request", err.code)
			assert.are.equal("unknown 'league' '" .. name .. "'; leagues: Rise of Tests, Standard", err.message)
		end
		assert.are.equal(1, #paths(unknown))
	end)

	it("returns up to the limit, asking for at most 10 listings at a time", function()
		local all = ids(100)
		local many = sandbox({ leagues, found(all, 900), fetched({ unpack(all, 1, 10) }),
			fetched({ unpack(all, 11, 20) }), fetched({ unpack(all, 21, 25) }) })
		local one = sandbox({ leagues, found(all, 900), fetched(ids(1)) })
		local results = search_all({ { many, '"limit": 25' }, { one, '"limit": 1' } })

		local output = output_of(results[1])
		assert.are.same({ found = 900, fetched = 25 }, output.counts)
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

	local function assert_near(expected, value)
		assert.is_true(math.abs(expected - value) < 1e-6 * math.max(1, math.abs(expected)), value .. " is not " .. expected)
	end

	it("lowers the minimum weight and searches again when it finds too few", function()
		local box = sandbox({ leagues, found(ids(3), nil, "First"), found(ids(20), nil, "Second"), fetched(ids(10)) })
		local output = search(box)
		local sent = minimums(box)
		assert.are.equal(2, #sent)
		assert_near(sent[1] / 2, sent[2])
		assert.are.same({ found = 20, fetched = 10 }, output.counts)
		assert.is_truthy(output.url:find("/Second$"), output.url)
	end)

	it("raises the minimum weight and searches again when it finds too many", function()
		local box = sandbox({ leagues, found(ids(100), 10000, "First"), fetched(ids(10)),
			found(ids(40, "best"), nil, "Second"), fetched(ids(10, "best")) })
		local output = search(box)
		local sent = minimums(box)
		assert.are.equal(2, #sent)
		-- 90.5 is the weight of the first listing.
		assert_near((sent[1] + 90.5) / 2, sent[2])
		assert.are.same({ found = 40, fetched = 10 }, output.counts)
		assert.are.equal("Seller of best1", output.listings[1].seller)
		assert.is_truthy(output.url:find("/Second$"), output.url)
	end)

	it("prints an empty list when nothing is found", function()
		local nothing = found({}, 0, "Empty")
		local output = search(sandbox({ leagues, nothing, nothing, nothing, nothing, nothing }))
		assert.are.same({ found = 0, fetched = 0 }, output.counts)
		assert.are.same({}, output.listings)
		assert.is_truthy(output.url:find("/Empty$"), output.url)
	end)

	it("does not search again when it finds exactly as many as the limit", function()
		local box = sandbox({ leagues, found(ids(3)), fetched(ids(3)) })
		assert.are.same({ found = 3, fetched = 3 }, search(box, '"limit": 3').counts)
		assert.are.equal(3, #paths(box))
	end)

	it("takes the next listings in place of those gone since the search", function()
		local function gone_and(...)
			return answer('{"result": [null' .. table.concat(tablex.imap(function(id)
				return "," .. dkjson.encode(listing(id))
			end, { ... })) .. "]}")
		end
		local replaced = sandbox({ leagues, found(ids(5)), gone_and("item2"), fetched({ "item3" }) })
		local ran_out = sandbox({ leagues, found(ids(2)), gone_and("item2") })
		local too_many = sandbox({ leagues, found(ids(100), 10000), gone_and(), fetched({ "item2" }),
			found(ids(40, "best")), fetched({ "best1" }) })
		local results = search_all({ { replaced, '"limit": 2' }, { ran_out, '"limit": 2' }, { too_many, '"limit": 1' } })
		local function sellers(result)
			return tablex.imap(function(item)
				return item.seller
			end, output_of(result).listings)
		end
		assert.are.same({ "Seller of item2", "Seller of item3" }, sellers(results[1]))
		assert.are.equal("api/trade2/fetch/item3?query=Query1", paths(replaced)[4])
		assert.are.same({ "Seller of item2" }, sellers(results[2]))
		assert.are.same({ found = 2, fetched = 1 }, output_of(results[2]).counts)
		assert.are.same({ "Seller of best1" }, sellers(results[3]))
	end)
end)

describe("the limits of the trade site", function()
	it("make the search wait for the time the site gives after a 429 and try again", function()
		-- HTTP/2 answers have their headers in lower case.
		local refused = answer({ error = { code = 3, message = "Rate limit exceeded" } }, 429, { "retry-after: 3" })
		local on_search = sandbox({ leagues, refused, found(ids(12)), fetched(ids(10)) })
		local on_leagues = sandbox({ refused, leagues, found(ids(12)), fetched(ids(10)) })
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

-- For LUA_INIT, in tests about something other than how long a wait takes: a sleep moves
-- the clock of the process instead.
local skip_waits = [[
	local time, skipped = os.time, 0
	os.time = function(date)
		return date and time(date) or time() + skipped
	end
	require("socket").sleep = function(seconds)
		skipped = skipped + seconds
	end
]]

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
		box.env.LUA_INIT = skip_waits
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
