-- The trade site as the specs see it: its answers, a `curl` that gives them and the runs
-- of `pob-agent trade` against it. A spec that uses it needs `after_each(support.clean_up)`.
local dkjson = require("dkjson")
local luassert = require("luassert")
local mime = require("mime")
local tablex = require("pl.tablex")
local zlib = require("zlib")
local support = require("support")

local trade_site = {}

trade_site.access_token = "access0123456789abcdef"
trade_site.refresh_token = "refresh0123456789abcdef"

-- One answer of the site: a table is written as JSON, a text goes as it is.
function trade_site.answer(body, status, headers)
	local lines = { "HTTP/2 " .. (status or 200) .. " ", "content-type: application/json" }
	for _, header in ipairs(headers or {}) do
		lines[#lines + 1] = header
	end
	return { response = table.concat(lines, "\r\n") .. "\r\n\r\n"
		.. (type(body) == "table" and dkjson.encode(body) or body) }
end

trade_site.leagues = trade_site.answer({ result = {
	{ id = "Old League", realm = "pc", text = "Old League" },
	{ id = "Rise of Tests", realm = "poe2", text = "Rise of Tests" },
	{ id = "Standard", realm = "poe2", text = "Standard" },
} })

-- A response of the real site, recorded on 2026-12-26 without what identifies the sellers.
function trade_site.recorded(name)
	return { response = support.read(support.root .. "/agent/spec/fixtures/trade/" .. name .. ".http") }
end

-- The ids "<prefix>1" to "<prefix><count>".
function trade_site.ids(count, prefix)
	local list = {}
	for index = 1, count do
		list[index] = (prefix or "item") .. index
	end
	return list
end

-- The answer to a search that found the ids, or `total` when there are more.
function trade_site.found(list, total, id)
	return trade_site.answer({ id = id or "Query1", total = total or #list,
		result = setmetatable(list, { __jsontype = "array" }) })
end

-- The same for a search that matched more than the site counts: some listings are missing.
function trade_site.found_part(list, total, id)
	return trade_site.answer({ id = id or "Query1", total = total, inexact = true,
		result = setmetatable(list, { __jsontype = "array" }) })
end

-- A listing as the site gives it, of a ring. `item` replaces some of the item's fields, and
-- `price` those of the price.
function trade_site.listing(id, item, price)
	return {
		id = id,
		listing = {
			account = { name = "Seller of " .. id },
			price = tablex.merge({ type = "~b/o", amount = 1.5, currency = "divine" }, price or {}, true),
		},
		item = tablex.merge({
			rarity = "Rare", name = "Doom Loop", typeLine = "Sapphire Ring", ilvl = 80,
			implicitMods = { { description = "+25% to [Resistances|Cold Resistance]" } },
			explicitMods = { { description = "+50 to maximum Life" } },
			pseudoMods = { { description = "Sum: 90.5" } },
		}, item or {}, true),
	}
end

-- An explicit mod as the site gives it, for a listing(): the line, the stat hash and the name of
-- its affix and its level. The site leaves the level out when it is 1, and `flags` too when the
-- mod has no mark. `ranges` are those of the values of the mod, each as its two ends.
function trade_site.rolled_mod(line, hash, affix, level, flags, ranges)
	local magnitudes = tablex.imap(function(range)
		return { min = tostring(range[1]), max = tostring(range[2]) }
	end, ranges or { { 1, 2 } })
	return {
		description = line, hash = "stat.explicit.stat_" .. hash, flags = flags,
		mods = { { name = affix, tier = "P1", level = level, magnitudes = magnitudes } },
	}
end

-- The answer to a fetch of the listings, each given whole or by its id.
function trade_site.fetched(list)
	return trade_site.answer({ result = tablex.imap(function(given)
		return type(given) == "table" and given or trade_site.listing(given)
	end, list) })
end

-- A home folder with a session that ends in that many seconds, or with none for false,
-- and a `curl` with the given answers.
function trade_site.sandbox(answers, seconds)
	local folder = support.temp_dir(support.on_cleanup)
	local config = folder .. "/home/.config/pob-agent"
	support.mkdir(config)
	if seconds ~= false then
		support.write(config .. "/token.json", dkjson.encode({
			accessToken = trade_site.access_token,
			refreshToken = trade_site.refresh_token,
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

-- For LUA_INIT, in tests about something other than how long a wait takes: a sleep moves
-- the clock of the process instead.
trade_site.skip_waits = [[
	local time, skipped = os.time, 0
	os.time = function(date)
		return date and time(date) or time() + skipped
	end
	require("socket").sleep = function(seconds)
		skipped = skipped + seconds
	end
]]

-- For LUA_INIT, in tests about how long a wait takes: the clock of the process moves only while
-- it sleeps, which it really does. A second that ends while the tool works would else make the
-- wait that it announces one shorter.
trade_site.steady_clock = [[
	local time, socket = os.time, require("socket")
	local sleep, now = socket.sleep, os.time()
	os.time = function(date)
		return date and time(date) or now
	end
	socket.sleep = function(seconds)
		sleep(seconds)
		now = now + seconds
	end
]]

-- The sandbox of a recorded search. One with an incomplete answer is repeated, and gets the
-- same answer each time.
function trade_site.recorded_box(name)
	local search = trade_site.recorded(name .. "-search")
	local answers = { trade_site.recorded("leagues"), search, trade_site.recorded(name .. "-fetch") }
	if search.response:find('"inexact":true', 1, true) then
		for _ = 2, 5 do
			answers[#answers + 1] = search
		end
	end
	local box = trade_site.sandbox(tablex.insertvalues(answers,
		{ trade_site.recorded("currency-names"), trade_site.recorded("exchange-rates") }))
	box.env.LUA_INIT = trade_site.skip_waits
	return box
end

-- The sandbox of a search that finds the listings and nothing else.
function trade_site.handmade_box(listings)
	local list = trade_site.found(tablex.imap(function(listing)
		return listing.id
	end, listings), 50)
	return trade_site.sandbox({ trade_site.leagues, list, trade_site.fetched(listings) })
end

-- Runs one search per case, `{ box, fields = , build = }`: `fields` is the rest of the
-- request, as JSON text, and may name another slot; `build` is the fixture unless given.
-- `exe` is another executable to run. No run may show the token.
function trade_site.search_all(cases, exe)
	local runs = {}
	for index, case in ipairs(cases) do
		local request = case[1].folder .. "/request.json"
		local fields = case.fields or ""
		if not fields:find('"slot"', 1, true) then
			fields = '"slot": "Ring 1"' .. (fields ~= "" and ", " .. fields or "")
		end
		support.write(request, "{" .. fields .. "}")
		runs[index] = { { "trade", case.build or support.fixture, "--request", request }, { env = case[1].env, exe = exe } }
	end
	local results = support.run_all(runs)
	for index, result in ipairs(results) do
		support.assert_hidden({ trade_site.access_token, trade_site.refresh_token }, result,
			cases[index][1].curl.requests())
	end
	return results
end

function trade_site.output_of(result)
	luassert.are.equal(0, result.code, result.stdout .. result.stderr)
	return support.decode(result.stdout)
end

-- The output of one search that must succeed, and what it wrote on standard error.
function trade_site.search(box, fields)
	local result = trade_site.search_all({ { box, fields = fields } })[1]
	return trade_site.output_of(result), result.stderr
end

-- The listings of an output by the id they were made with.
function trade_site.by_seller(output)
	local list = {}
	for _, listing in ipairs(output.listings) do
		list[listing.seller:match("^Seller of (.*)$")] = listing
	end
	return list
end

-- What `stats` prints for each of the builds.
function trade_site.stats_of(builds)
	return tablex.imap(function(result)
		luassert.are.equal(0, result.code, result.stdout .. result.stderr)
		return support.decode(result.stdout)
	end, support.run_all(tablex.imap(function(text)
		return { { "stats", support.build_file(text) } }
	end, builds)))
end

-- The changes of a listing by stat, for the player or for the minion.
function trade_site.changes_by_stat(listing, kind)
	local found = {}
	for _, change in ipairs(listing.changes) do
		if change.kind == (kind or "player") then
			luassert.is_nil(found[change.stat], "listed twice: " .. change.stat)
			found[change.stat] = change
		end
	end
	return found
end

-- Fails unless the changes are the differences between two maps of stats, and only those.
function trade_site.assert_changes(before, after, changes)
	for stat in pairs(tablex.merge(before, after, true)) do
		if before[stat] == after[stat] then
			luassert.is_nil(changes[stat], stat .. " did not change")
		else
			luassert.is_truthy(changes[stat], stat .. " is missing")
			support.assert_near(before[stat], changes[stat].before, stat)
			support.assert_near(after[stat], changes[stat].after, stat)
		end
	end
	for stat in pairs(changes) do
		luassert.is_truthy(before[stat] or after[stat], "`stats` does not print " .. stat)
	end
end

-- The league and the query in the address of a search, read as the site does: the ids in its
-- recorded answers are queries in the same form.
function trade_site.linked(url)
	local league, id = url:match("^https://www%.pathofexile%.com/trade2/search/poe2/([^/]+)/([%w_=-]+)$")
	assert(league, "not the address of a search: " .. url)
	-- 31 is for gzip only.
	local text = zlib.inflate(31)(mime.unb64((id:gsub("-", "+"):gsub("_", "/"))))
	return league, support.decode(text)
end

-- The addresses asked for, without the site's.
function trade_site.paths(box)
	local list = {}
	for index, request in ipairs(box.curl.requests()) do
		list[index] = request.options.url:gsub("^https://www%.pathofexile%.com/", "")
	end
	return list
end

return trade_site
