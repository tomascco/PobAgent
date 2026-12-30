-- Searches trade2 with a query of trade_query and returns the listings. PoB's own code
-- queues the requests, respects the site's limits and reads the answers; this sends what it
-- queues, one request at a time, waits in its place and adjusts the minimum weight.
-- luacheck: globals launch main new LoadModule
local socket = require("socket")
local tablex = require("pl.tablex")
local utils = require("pl.utils")
local json = require("json")
local mod_sources = require("mod_sources")
local rolls = require("rolls")
local trade_query = require("trade_query")

local trade_search = {}

local realm = "poe2"

-- What PoB says when a search finds nothing, which is not an error here.
local nothing_found = "No Matching Results Found"

-- The most ids that the site takes in one request for listings.
local ids_per_fetch = 10

-- The most searches of one command.
local max_searches = 5

-- How many times one request is sent while the site answers that there are too many.
local max_attempts = 5

local function failure(code, message)
	return nil, { code = code, message = message }
end

local function unexpected(reason)
	return failure("invalid_response", "cannot understand the answer of the trade site: " .. tostring(reason))
end

-- What the site says of an error in its answer, if anything.
local function site_message(body)
	local err = json.is_object(body) and body.error
	if json.is_object(err) and err.message then
		return tostring(err.message)
	end
	return type(err) == "string" and err or nil
end

-- Refuses an answer that PoB cannot use. One with status 429 is for PoB, which asks again.
local function check_response(response, download_err)
	if not response.status then
		return failure("network_failed", "cannot reach the trade site: " .. download_err)
	elseif response.status == 429 then
		return true
	elseif response.status == 401 then
		return failure("login_required", "the trade site refused the session; run `pob-agent login`")
	end
	local body, json_err = json.decode(response.body)
	local message = site_message(body)
	if response.status ~= 200 or message then
		return failure("site_error", "the trade site answered with an error: "
			.. (download_err or "Response code: 200") .. (message and " (" .. message .. ")" or ""))
	elseif not json.is_object(body) then
		return unexpected(json_err and "it is not valid JSON: " .. json_err or "it is not a JSON object")
	end
	return true
end

-- Sends a request as PoB gave it to launch:DownloadPage. Returns the response, without the
-- token wherever the site repeated it, and PoB's message for a status that is not 200; or
-- nil twice and the error.
local function download(network, token, request)
	local response, message = network.download(request.url, request.params)
	local function hide_token(text)
		return (text:gsub(utils.escape(token), "[token]"))
	end
	response.header = hide_token(response.header)
	response.body = hide_token(response.body)
	if network.record and response.status then
		local recorded, record_err = network.record(request.kind, response)
		if not recorded then
			return nil, nil, record_err
		end
	end
	local usable, response_err = check_response(response, message)
	if not usable then
		return nil, nil, response_err
	end
	-- PoB looks for this header as HTTP/1.1 writes it.
	response.header = response.header:gsub("\nretry%-after:", "\nRetry-After:")
	return response, message
end

-- The queued request that can go first, as its kind (the name of its queue), when it may be
-- sent and how many times it already was. Nil when there is none.
local function next_request(requests)
	local first
	for kind, queue in pairs(requests.requestQueue) do
		if queue[1] then
			local limiter = requests.rateLimiter
			local time = math.max(queue[1].retryTime or 0, limiter:NextRequestTime(limiter:GetPolicyName(kind), os.time()))
			if not first or time < first.time then
				first = { kind = kind, time = time, attempts = queue[1].attempts or 0 }
			end
		end
	end
	return first
end

-- Waits until PoB's rate limiter lets the request go.
local function wait_for_turn(network, request)
	local seconds = request.time - os.time()
	if seconds > 0 then
		network.announce(seconds)
		socket.sleep(seconds)
	end
end

-- Sends the first request of PoB's queue and gives PoB the response.
local function send_next(context)
	local requests, network = context.requests, context.network
	local request = next_request(requests)
	if not request then
		return unexpected("PoB found no result in it")
	elseif request.attempts >= max_attempts then
		return failure("rate_limited", "the trade site still answers that there are too many requests, after "
			.. max_attempts .. " attempts; try again later")
	end
	wait_for_turn(network, request)

	-- Asked for each time, since the session may end during a long wait.
	local token, token_err = network.token()
	if not token then
		return nil, token_err
	end
	local sent
	local saved_token, saved_download = main.api.authToken, launch.DownloadPage
	main.api.authToken = token
	launch.DownloadPage = function(_, url, callback, params)
		sent = { kind = request.kind, url = url, callback = callback, params = params }
	end
	requests:ProcessQueue()
	main.api.authToken, launch.DownloadPage = saved_token, saved_download
	if not sent then
		-- The clock that PoB reads has not reached the time yet.
		return true
	end
	local response, message, err = download(network, token, sent)
	if not response then
		return nil, err
	end
	local understood, callback_err = pcall(sent.callback, response, message)
	if not understood then
		return unexpected(callback_err)
	end
	return true
end

-- Runs an action that queues requests and sends them until it calls the function it is
-- given, as PoB calls its callbacks: with a result, or with nil and a message. Returns the
-- result, or nil and the error.
local function await(context, action)
	local result, message
	local function done(...)
		if result == nil and message == nil then
			result, message = ...
		end
	end
	action(done)
	while result == nil and message == nil do
		local sent, err = send_next(context)
		-- PoB may give its answer and still fail after that.
		if not sent and result == nil and message == nil then
			return nil, err
		end
	end
	if message then
		return unexpected(message)
	end
	return result
end

-- PoB's object that talks to the site.
local function new_requests()
	local requests = new("TradeQueryRequests"):TradeQueryRequests()
	-- PoB keeps a list of requests under way only for the policies it knows, and fails when
	-- the site names another.
	setmetatable(requests.rateLimiter.pendingRequests, { __index = function(pending, policy)
		pending[policy] = {}
		return pending[policy]
	end })
	-- PoB asks for the leagues outside its queue, and so without its rate limiter.
	requests.requestQueue.leagues = {}
	requests.rateLimiter.policyNames.leagues = "trade-leagues"
	return requests
end

-- What the requests of one command share: PoB's `requests` and its trade `helpers`, the
-- `site_texts` of the stats, by trade id, the `network` and `write_tags` of trade_search.run()
-- and the `listings` fetched so far, by id, with false for one that is gone since its search.
local function new_context(network, write_tags)
	local helpers = LoadModule("Classes/TradeHelpers")
	return {
		requests = new_requests(),
		helpers = helpers,
		site_texts = mod_sources.site_texts(helpers.getTradeStats()),
		network = network,
		write_tags = write_tags,
		listings = {},
	}
end

-- The names of the PoE2 leagues, in the site's order.
local function fetch_leagues(context)
	local requests = context.requests
	return await(context, function(done)
		table.insert(requests.requestQueue.leagues, {
			url = requests.hostName .. "api/trade2/data/leagues",
			callback = function(body)
				local leagues = {}
				for _, league in ipairs(json.decode(body).result) do
					if league.realm == realm then
						leagues[#leagues + 1] = league.id
					end
				end
				if #leagues == 0 then
					return done(nil, "it lists no PoE2 league")
				end
				done(leagues)
			end,
		})
	end)
end

-- The league to search: the one asked for or else the first.
local function choose_league(leagues, asked)
	if not asked then
		return leagues[1]
	elseif tablex.find(leagues, asked) then
		return asked
	end
	return failure("invalid_request", "unknown 'league' '" .. asked .. "'; leagues: " .. table.concat(leagues, ", "))
end

-- The address that opens a search on the site, by its id.
local function search_address(requests, league, id)
	return requests:buildUrl(requests.hostName .. "trade2/search", realm, league, id)
end

-- Searches once, for the listings with at least that weight, heaviest first, or for the
-- cheapest ones when the query has no weights. Returns the search: its `query`, its `minimum`,
-- its place in the `order` of the searches, its `url`, the `id` that the site gave it, how many
-- it matched (`total`), the `ids` of the first of them and whether it is `complete`. The site
-- stops counting at some number of matches, says so with `inexact`, and orders only those it
-- kept: the best ones may be missing. Without weights nothing says that the first ones are the
-- best, so all that it matched have to be there. Or returns nil and the error.
local function search_from(context, league, query, minimum, order)
	local requests = context.requests
	local adjusted = tablex.deepcopy(query)
	local sort = { price = "asc" }
	if trade_query.has_weights(query) then
		adjusted.stats[1].value.min = minimum
		sort = { ["statgroup.0"] = "desc" }
	end
	local body = json.encode({ query = adjusted, sort = sort })
	local answer, err = await(context, function(done)
		requests:PerformSearch(realm, league, body, function(answer, message)
			if message and message ~= nothing_found then
				return done(nil, message)
			end
			done(answer)
		end)
	end)
	if not answer then
		return nil, err
	elseif type(answer.id) ~= "string" or type(answer.total) ~= "number" then
		return unexpected("the search has no id or no total")
	end
	local found = answer.result or {}
	return {
		query = adjusted,
		minimum = minimum,
		order = order,
		url = search_address(requests, league, answer.id),
		id = answer.id,
		total = answer.total,
		ids = found,
		complete = answer.inexact ~= true and (trade_query.has_weights(query) or #found >= answer.total),
	}
end

-- Queues PoB's request for the listings, which calls done(listings, message). PoB makes a text
-- of each item and forgets the rest of what the site says of it, which the tags and the `rolls`,
-- the filters for what the item rolled, need.
local function queue_fetch(context, address, done)
	local requests = context.requests
	local answer
	requests:FetchResultBlock(address, function(listings, message)
		if not listings then
			return done(nil, message)
		end
		local items = {}
		for _, entry in ipairs(json.decode(answer).result) do
			-- One that is gone is null.
			if json.is_object(entry) then
				items[entry.id] = entry.item
			end
		end
		for _, listing in ipairs(listings) do
			local item = items[listing.id]
			listing.item_string = context.write_tags(listing.item_string, item)
			listing.rolls = rolls.filters(context.helpers, context.site_texts, item)
		end
		done(listings)
	end)
	-- PoB gives the answer only to the request that it has just put at the end of its queue.
	local queue = requests.requestQueue.fetch
	local request = queue[#queue]
	local read = request.callback
	request.callback = function(body, message)
		answer = body
		read(body, message)
	end
end

-- Fetches those of the ids of a search that the context does not have yet, in one request,
-- and adds them to its listings. Returns true, or nil and the error.
local function fetch(context, search, ids)
	local listings = context.listings
	local missing = tablex.filter(ids, function(id)
		return listings[id] == nil
	end)
	if #missing == 0 then
		return true
	end
	local block, err = await(context, function(done)
		queue_fetch(context, context.requests.hostName .. "api/trade2/fetch/" .. table.concat(missing, ",")
			.. "?query=" .. search.id, done)
	end)
	if not block then
		return nil, err
	end
	for _, id in ipairs(missing) do
		listings[id] = false
	end
	for _, listing in ipairs(block) do
		listings[listing.id] = listing
	end
	return true
end

-- The weight of a listing in the query, as the site says it.
local function weight_of(listing)
	return tonumber(listing.weight) or 0
end

-- A higher minimum than that of an incomplete search: halfway to its best listing, so that
-- it leaves something to find. It fetches the first listings of the search for that.
local function higher_minimum(context, search)
	local first = tablex.sub(search.ids, 1, ids_per_fetch)
	local fetched, err = fetch(context, search, first)
	if not fetched then
		return nil, err
	end
	local highest = 0
	for _, id in ipairs(first) do
		local listing = context.listings[id]
		highest = math.max(highest, listing and weight_of(listing) or 0)
	end
	if highest > search.minimum then
		return (search.minimum + highest) / 2
	end
	-- All of them are gone since the search, or have no more than the minimum.
	return search.minimum * 1.5
end

-- Searches until a complete answer has `limit` listings, or max_searches times: with a higher
-- minimum after an incomplete answer and a lower one after a complete one with too few. PoB
-- does the same, but takes an answer as incomplete only from 10,000 matches on, which the
-- site does not count to. A query without weights has no minimum to change, and is sent once.
-- Returns the searches, or nil and the error.
local function search_until_complete(context, league, query, limit)
	if not trade_query.has_weights(query) then
		local search, err = search_from(context, league, query, nil, 1)
		return search and { search }, err
	end
	local searches = {}
	local minimum = query.stats[1].value.min
	-- The highest minimum known to be incomplete, and the lowest one known to have too few.
	local incomplete, too_few
	while true do
		local search, err = search_from(context, league, query, minimum, #searches + 1)
		if not search then
			return nil, err
		end
		searches[#searches + 1] = search
		if search.complete and search.total >= limit or #searches == max_searches then
			return searches
		elseif search.complete then
			too_few = minimum
		else
			incomplete = minimum
		end
		if incomplete and too_few then
			minimum = (incomplete + too_few) / 2
		elseif too_few then
			minimum = too_few / 2
		else
			minimum, err = higher_minimum(context, search)
			if not minimum then
				return nil, err
			end
		end
	end
end

-- The searches whose listings are of use, best first: only the last one when it is complete
-- and has `limit` listings. Otherwise all of them. A complete one has all that weigh at least
-- its minimum, so the one with the lowest comes first; in an incomplete one, the higher the
-- minimum, the fewer of the best are missing.
local function useful_searches(searches, limit)
	local last = searches[#searches]
	if last.complete and last.total >= limit then
		return { last }
	end
	local sorted = tablex.copy(searches)
	table.sort(sorted, function(a, b)
		if a.complete ~= b.complete then
			return a.complete
		elseif a.complete then
			return a.minimum < b.minimum
		end
		return a.minimum > b.minimum
	end)
	return sorted
end

-- The ids of the searches, none twice: each with the `search` to fetch it from, the first
-- that has it, the `last` one made that has it, and its own `position` in the list. Of the
-- incomplete searches, only the best is worth more requests: the others give just what is in
-- `listings` already.
local function candidates_of(searches, listings)
	local candidates, by_id = {}, {}
	local has_incomplete = false
	for _, search in ipairs(searches) do
		local only_fetched = has_incomplete and not search.complete
		has_incomplete = has_incomplete or not search.complete
		for _, id in ipairs(search.ids) do
			local known = by_id[id]
			if known then
				known.last = search.order > known.last.order and search or known.last
			elseif not only_fetched or listings[id] then
				by_id[id] = { id = id, search = search, last = search, position = #candidates + 1 }
				candidates[#candidates + 1] = by_id[id]
			end
		end
	end
	return candidates
end

-- Takes up to `most` candidates of one search from the front of the queue, with one request
-- at most. Returns those that are still on sale, or nil and the error.
local function take(context, queue, most)
	local search = queue[1].search
	local taken = {}
	while #taken < most and queue[1] and queue[1].search == search do
		taken[#taken + 1] = table.remove(queue, 1)
	end
	local fetched, err = fetch(context, search, tablex.imap(function(candidate)
		return candidate.id
	end, taken))
	if not fetched then
		return nil, err
	end
	return tablex.filter(taken, function(candidate)
		return context.listings[candidate.id]
	end)
end

local function by_position(a, b)
	return a.position < b.position
end

-- The heaviest `most` of the candidates taken from the queue and of those in it that were
-- fetched already, which other searches may have given. Returns them and the queue of the
-- others, in the order of the candidates.
local function heaviest(context, taken, queue, most)
	local listings = context.listings
	local best, others = tablex.copy(taken), {}
	for _, candidate in ipairs(queue) do
		table.insert(listings[candidate.id] and best or others, candidate)
	end
	table.sort(best, function(a, b)
		local left, right = weight_of(listings[a.id]), weight_of(listings[b.id])
		if left ~= right then
			return left > right
		end
		return by_position(a, b)
	end)
	while #best > most do
		table.insert(others, table.remove(best))
	end
	table.sort(others, by_position)
	return best, others
end

-- The best `limit` listings of the queue. Returns them and the queue of the others, or nil
-- twice and the error.
local function take_best(context, queue, limit)
	local taken = {}
	while #taken < limit and queue[1] do
		local more, err = take(context, queue, math.min(limit - #taken, ids_per_fetch))
		if not more then
			return nil, nil, err
		end
		tablex.insertvalues(taken, more)
	end
	return heaviest(context, taken, queue, limit)
end

-- The next listings of the queue, with one request unless all that it asks for are gone:
-- only a few may be of use, and the site limits how often it is asked. Returns them, none when
-- the queue is empty, and the queue of the others, or nil twice and the error.
local function take_next(context, queue)
	local taken = {}
	while #taken == 0 and queue[1] do
		local err
		taken, err = take(context, queue, ids_per_fetch)
		if not taken then
			return nil, nil, err
		end
	end
	-- No more than were taken: what is still to be fetched weighs no more than those, but may
	-- weigh more than the others.
	return heaviest(context, taken, queue, #taken)
end

-- The address that opens only the listing on the site: the query that found it, with its
-- seller and its weight, as PoB's trade pane does, or else its price and what it rolled. The
-- site takes a query in place of an id.
local function listing_address(context, league, query, listing)
	local exact = tablex.deepcopy(query)
	exact.filters = exact.filters or {}
	exact.filters.trade_filters = exact.filters.trade_filters or { filters = {} }
	local trade_filters = exact.filters.trade_filters.filters
	trade_filters.account = { input = listing.trader }
	local weight = weight_of(listing)
	if weight > 0 then
		-- The site filters by the exact weight, but may give it rounded.
		exact.stats[1].value = { min = weight - 1, max = weight + 1 }
	else
		-- It gives none when the query has no weights.
		trade_filters.price = { option = listing.currency, min = listing.amount, max = listing.amount }
		if #listing.rolls > 0 then
			table.insert(exact.stats, { type = "and", filters = listing.rolls })
		end
	end
	return search_address(context.requests, league, (context.helpers.B64GzipEncode(json.encode(exact))))
end

-- The candidates as evaluation.judge() takes them, with the last `search` that has each,
-- which is for trade_search.take_source().
local function describe(context, league, candidates)
	return tablex.imap(function(candidate)
		local listing = context.listings[candidate.id]
		return {
			item = listing.item_string,
			price = { amount = listing.amount, currency = listing.currency },
			seller = listing.trader,
			url = listing_address(context, league, candidate.last.query, listing),
			search = candidate.last,
		}
	end, candidates)
end

-- Searches for the query, from trade_query.build(), starting from its minimum weight if it has
-- weights.
-- `options` has the `limit` of listings and the `league`, which may be absent. `network` has
-- the functions `download`, from http.downloader(); `token`, which returns the access token;
-- `announce`, called with the seconds of each wait; and `record`, which may be absent, called
-- with the kind of each request and its response. `write_tags` is what mod_tags.writer()
-- returned. PoB must have a build loaded.
-- Returns the result and a function that fetches the next listings: it returns them, an empty
-- list when none is left, or nil and the error. The result has the `league`, the `listings`,
-- each with the `url` that opens only it, the last `search` made, for
-- trade_search.take_source(), and whether the listings, with those that the function returns,
-- are all of a `complete` search. When the search fails, returns nil twice and the error.
function trade_search.run(query, options, network, write_tags)
	local context = new_context(network, write_tags)
	local leagues, leagues_err = fetch_leagues(context)
	if not leagues then
		return nil, nil, leagues_err
	end
	local league, league_err = choose_league(leagues, options.league)
	if not league then
		return nil, nil, league_err
	end
	local searches, search_err = search_until_complete(context, league, query, options.limit)
	if not searches then
		return nil, nil, search_err
	end
	local useful = useful_searches(searches, options.limit)
	local best, queue, fetch_err = take_best(context, candidates_of(useful, context.listings), options.limit)
	if not best then
		return nil, nil, fetch_err
	end
	return {
		league = league,
		search = searches[#searches],
		-- The incomplete ones come last.
		complete = useful[#useful].complete,
		listings = describe(context, league, best),
	}, function()
		local more, others, err = take_next(context, queue)
		if not more then
			return nil, err
		end
		queue = others
		return describe(context, league, more)
	end
end

-- Takes what they have of their search off the listings, which are those of the result of
-- trade_search.run() and of its function, or copies of them with more fields. Returns the
-- `url` of the last search that has any of them, or of the last one made when there is no
-- listing, and how many that search `found`.
function trade_search.take_source(result, listings)
	local last
	for _, listing in ipairs(listings) do
		if not last or listing.search.order > last.order then
			last = listing.search
		end
		listing.search = nil
	end
	last = last or result.search
	return { url = last.url, found = last.total }
end

return trade_search
