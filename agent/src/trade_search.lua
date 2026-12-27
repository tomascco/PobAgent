-- Searches trade2 with a query of trade_query and returns the listings. PoB's own code
-- queues the requests, respects the site's limits, adjusts the query and reads the
-- answers; this sends what it queues, one request at a time, and waits in its place.
-- luacheck: globals launch main new
local socket = require("socket")
local tablex = require("pl.tablex")
local utils = require("pl.utils")
local json = require("json")

local trade_search = {}

local realm = "poe2"

-- What PoB says when a search finds nothing, which is not an error here.
local nothing_found = "No Matching Results Found"

-- The most ids that the site takes in one request for listings.
local ids_per_fetch = 10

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
local function send_next(requests, network)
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
local function await(requests, network, action)
	local result, message
	local function done(...)
		if result == nil and message == nil then
			result, message = ...
		end
	end
	action(done)
	while result == nil and message == nil do
		local sent, err = send_next(requests, network)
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

-- PoB's object that talks to the site, for a search of up to `limit` listings.
local function new_requests(limit)
	local requests = new("TradeQueryRequests"):TradeQueryRequests()
	-- PoB searches again unless it finds more than this, and `limit` listings are enough.
	requests.maxFetchPerSearch = limit - 0.5
	-- PoB keeps a list of requests under way only for the policies it knows, and fails when
	-- the site names another.
	setmetatable(requests.rateLimiter.pendingRequests, { __index = function(pending, policy)
		pending[policy] = {}
		return pending[policy]
	end })
	-- PoB asks for the leagues outside its queue, and so without its rate limiter.
	requests.requestQueue.leagues = {}
	requests.rateLimiter.policyNames.leagues = "trade-leagues"

	-- For each search by its id, how many of its ids were asked for already.
	requests.asked = {}

	-- Asks for the listings of ids[first] to ids[last], in one request. The callback gets
	-- those still on sale, in the order of `ids`, or nil and a message.
	function requests:FetchRange(ids, first, last, query_id, callback)
		self.asked[query_id] = last
		self:FetchResultBlock(self.hostName .. "api/trade2/fetch/" .. table.concat(ids, ",", first, last)
			.. "?query=" .. query_id, function(block, message)
			if message then
				return callback(nil, message)
			end
			local by_id = {}
			for _, listing in ipairs(block) do
				by_id[listing.id] = listing
			end
			local listings = {}
			for index = first, last do
				listings[#listings + 1] = by_id[ids[index]]
			end
			callback(listings)
		end)
	end

	-- In place of PoB's, which never answers when a listing is gone since the search. It goes
	-- on through `ids` until it has enough. The listings come in the order of `ids`.
	function requests:FetchResults(ids, query_id, callback)
		local listings = {}
		local function fetch_from(first)
			local last = math.min(first + math.min(limit - #listings, ids_per_fetch) - 1, #ids)
			if last < first then
				return callback(listings)
			end
			self:FetchRange(ids, first, last, query_id, function(fetched, message)
				if message then
					return callback(nil, message)
				end
				tablex.insertvalues(listings, fetched)
				fetch_from(last + 1)
			end)
		end
		fetch_from(1)
	end
	return requests
end

-- The names of the PoE2 leagues, in the site's order.
local function fetch_leagues(requests, network)
	return await(requests, network, function(done)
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

-- Searches and fetches the listings, with PoB raising or lowering the minimum weight of the
-- query and searching again. Returns the listings and the site's answer to the last search, or
-- nil twice and the error.
local function find_listings(requests, network, league, query)
	local last_search
	local perform = requests.PerformSearch
	function requests:PerformSearch(search_realm, search_league, text, callback)
		return perform(self, search_realm, search_league, text, function(answer, message)
			last_search = answer
			return callback(answer, message)
		end)
	end
	local body = json.encode({ query = query, sort = { ["statgroup.0"] = "desc" } })
	local listings, err = await(requests, network, function(done)
		requests:SearchWithQueryWeightAdjusted(realm, league, body, function(found, message)
			if message == nothing_found then
				return done({})
			end
			done(found, message)
		end)
	end)
	if not listings then
		return nil, nil, err
	elseif type(last_search.id) ~= "string" or type(last_search.total) ~= "number" then
		return nil, unexpected("the search has no id or no total")
	end
	return listings, last_search
end

-- The next listings of a search that find_listings() made, or an empty list when none is
-- left. They are as many as one request takes: only a few may be of use, and the site limits
-- how often it is asked.
local function fetch_more(requests, network, search)
	local ids = search.result or {}
	local listings = {}
	while #listings == 0 do
		local first = (requests.asked[search.id] or 0) + 1
		if first > #ids then
			break
		end
		local err
		listings, err = await(requests, network, function(done)
			requests:FetchRange(ids, first, math.min(first + ids_per_fetch - 1, #ids), search.id, done)
		end)
		if not listings then
			return nil, err
		end
	end
	return listings
end

-- PoB's listings as they are printed.
local function describe(found)
	return tablex.imap(function(listing)
		return {
			item = listing.item_string,
			price = { amount = listing.amount, currency = listing.currency },
			seller = listing.trader,
		}
	end, found)
end

-- Searches for the query, from trade_query.build(). `options` has the `limit` of listings
-- and the `league`, which may be absent. `network` has the functions `download`, from
-- http.downloader(); `token`, which returns the access token; `announce`, called with the
-- seconds of each wait; and `record`, which may be absent, called with the kind of each
-- request and its response. PoB must have a build loaded.
-- Returns the result and a function that fetches the next listings of the same search: it
-- returns them, an empty list when none is left, or nil and the error. When the search
-- fails, returns nil twice and the error.
function trade_search.run(query, options, network)
	local requests = new_requests(options.limit)
	local leagues, leagues_err = fetch_leagues(requests, network)
	if not leagues then
		return nil, nil, leagues_err
	end
	local league, league_err = choose_league(leagues, options.league)
	if not league then
		return nil, nil, league_err
	end
	local found, search, search_err = find_listings(requests, network, league, query)
	if not found then
		return nil, nil, search_err
	end
	return {
		league = league,
		-- The last search. When it found too few, PoB adds listings of the one before, so
		-- there may be more fetched than found.
		url = requests:buildUrl(requests.hostName .. "trade2/search", realm, league, search.id),
		counts = { found = search.total, fetched = #found },
		listings = describe(found),
	}, function()
		local more, more_err = fetch_more(requests, network, search)
		if not more then
			return nil, more_err
		end
		return describe(more)
	end
end

return trade_search
