-- Converts the prices of the listings with the exchange rates of PoB's trade pane, which
-- PoB downloads for every league at once and keeps in divine.
-- luacheck: globals launch new
local tablex = require("pl.tablex")

local exchange = {}

local realm = "poe2"

-- The currencies that every price is given in, as the trade site names them.
local targets = { "exalted", "chaos", "divine" }

-- What the responses are recorded as, in the order PoB asks for them.
local response_kinds = { "currency-names", "exchange-rates" }

-- Runs a function of PoB. Returns the request that it made with launch:DownloadPage, if
-- any, and its error, if it raised one.
local function capture_request(action, ...)
	local request
	local saved_download = launch.DownloadPage
	launch.DownloadPage = function(_, url, callback, params)
		request = { url = url, callback = callback, params = params }
	end
	local ok, err = pcall(action, ...)
	launch.DownloadPage = saved_download
	return request, not ok and err or nil
end

-- PoB's trade pane with the rates of the league, only for its functions about them: its
-- constructor changes the build's items tab. Returns nil and why when there are no rates,
-- or nil twice and the error when a response could not be recorded.
local function pull_rates(league, network)
	local pane = new("TradeQuery")
	pane.controls, pane.pbCurrencyConversion = {}, {}
	pane.pbRealm, pane.pbLeague = realm, league
	local notice
	pane.SetNotice = function(_, _, message)
		notice = message:gsub("^Error: ", "")
	end

	local last_url
	local request, pob_err = capture_request(pane.PullCXData, pane)
	for _, kind in ipairs(response_kinds) do
		if not request then
			break
		end
		last_url = request.url
		-- Out of any pcall, which would hide a Ctrl-C.
		local response, message = network.download(request.url, request.params)
		if network.record and response.status then
			local recorded, record_err = network.record(kind, response)
			if not recorded then
				return nil, nil, record_err
			end
		end
		request, pob_err = capture_request(request.callback, response, message)
	end

	local rates = pane.pbCurrencyConversion[realm]
	if not rates then
		return nil, "cannot get the exchange rates from " .. tostring(last_url) .. ": "
			.. tostring(notice or pob_err or "PoB found none")
	elseif not rates[league] then
		return nil, "there are no exchange rates for the league '" .. league .. "'"
	end
	return pane
end

-- The value of one unit of the currency in divine, or nil when PoB has no rate for it.
local function rate_of(pane, currency)
	local rate = pane:ConvertCurrencyToDivs(currency, 1)
	return rate and rate > 0 and rate or nil
end

-- The price in each of the targets that has a rate, and the currencies that have none. The
-- first is nil when the currency of the price has no rate.
local function convert(pane, price)
	local rate = rate_of(pane, price.currency)
	if not rate then
		return nil, { price.currency }
	end
	local prices, without_rate = {}, {}
	for _, target in ipairs(targets) do
		local target_rate = rate_of(pane, target)
		if target == price.currency then
			prices[target] = price.amount
		elseif target_rate then
			prices[target] = price.amount * rate / target_rate
		else
			without_rate[#without_rate + 1] = target
		end
	end
	return prices, without_rate
end

-- Adds to each listing that evaluation.judge() returned `prices`, its price in exalted, chaos
-- and divine, and `gainPer`, its gain for each orb of them. What cannot be converted is left
-- out, and `priceWarnings` of the result says why. `network` is that of trade_search.run():
-- `download` and, if any, `record`. Returns the result, or nil and the error, which is only
-- about recording the responses.
function exchange.add_prices(result, network)
	if #result.listings == 0 then
		return result
	end
	local pane, reason, err = pull_rates(result.league, network)
	if err then
		return nil, err
	elseif not pane then
		return tablex.merge(result, { priceWarnings = { reason } }, true)
	end
	local warnings, warned = {}, {}
	local listings = tablex.imap(function(listing)
		local prices, without_rate = convert(pane, listing.price)
		for _, currency in ipairs(without_rate) do
			if not warned[currency] then
				warned[currency] = true
				warnings[#warnings + 1] = "there is no exchange rate for '" .. currency .. "' in the league '"
					.. result.league .. "'"
			end
		end
		return tablex.merge(listing, {
			prices = prices,
			gainPer = prices and tablex.map(function(amount)
				return listing.gainPercent / amount
			end, prices),
		}, true)
	end, result.listings)
	return tablex.merge(result, {
		listings = listings,
		priceWarnings = #warnings > 0 and warnings or nil,
	}, true)
end

return exchange
