-- Judges the listings of a search in the build: equips each one through PoB's what-if
-- calculator and tells what changes. The build itself stays as it is.
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local calculation = require("calculation")
local items = require("items")
local mod_sources = require("mod_sources")
local requirements = require("requirements")
local runes = require("runes")
local stats = require("stats")
local trade_query = require("trade_query")
local trade_search = require("trade_search")

local evaluation = {}

-- PoB's item for the listing, or nil and why it is dropped.
local function read_item(build, slot, text)
	local item = items.read(text)
	if not item then
		return nil, "unparsed"
	elseif not build.itemsTab:IsItemValidForSlot(item, slot) then
		return nil, "wrongSlot"
	end
	return item
end

-- Whether a judged listing comes before another: by gain, then in the site's order. One
-- whose gain is not a number (nan) comes after all that have one.
local function comes_before(a, b)
	local order = calculation.gain_order(a.listing.gainPercent, b.listing.gainPercent)
	if order ~= nil then
		return order
	end
	return a.position < b.position
end

local function evaluation_failure(reason)
	return nil, { code = "evaluation_failed", message = "could not judge the listings in the build: "
		.. tostring(reason) }
end

-- What judges listings for the request, a list at a time. `weights` are PoB's entries for the
-- stats of the score. It has `add`, which judges a list; `kept`, the entries of the listings
-- that were not dropped so far; and `dropped`, how many were, by reason.
local function new_judge(build, request, weights)
	local judge_of = calculation.new_judge(build, weights, request.constraints, request.includeRunicWard)
	local before, output_before = judge_of.before, judge_of.output_before

	local items_tab = build.itemsTab
	local equipped = items_tab.items[items_tab.slots[request.slot].selItemId]
	local requires_anoint = false
	for _, mod in ipairs(request.requiredMods or {}) do
		if mod_sources.is_anoint(mod.tradeId) then
			requires_anoint = true
		end
	end

	-- The listing judged, or nil and why it is dropped.
	local function judge_listing(listing)
		local item, reason = read_item(build, request.slot, listing.item)
		if not item then
			return nil, reason
		end
		local adjusted = adjustment.apply(item, equipped, requires_anoint) or {}
		local override = { repSlotName = request.slot, repItem = item }
		-- Without the stats to print, which only the way that counts needs.
		local function judge_item()
			return judge_of.score(override)
		end
		local changed, judgement, listed_judgement = runes.apply(items_tab, item, equipped, request.runes, judge_item)
		if judgement.shortfall > 0 then
			return nil, "constraint"
		end
		local after, output_after = judge_of.after(override)
		tablex.update(adjusted, changed or {})
		local judged = tablex.merge(listing, {
			adjusted = next(adjusted) and adjusted or nil,
			gainPercent = judgement.gain,
			changes = stats.changes(before, after),
			unmet = requirements.unmet(output_before, output_after),
		}, true)
		if changed then
			judged.withoutRunes = { gainPercent = listed_judgement.gain }
			if request.constraints then
				judged.withoutRunes.keepsConstraint = listed_judgement.shortfall == 0
			end
		end
		return judged
	end

	local judge = { kept = {}, dropped = { unparsed = 0, wrongSlot = 0 } }
	if request.constraints then
		judge.dropped.constraint, judge.dropped.overLimit = 0, 0
	end
	local position = 0
	function judge.add(listings)
		for _, listing in ipairs(listings) do
			position = position + 1
			local judged, reason = judge_listing(listing)
			if judged then
				table.insert(judge.kept, { position = position, listing = judged })
			else
				judge.dropped[reason] = judge.dropped[reason] + 1
			end
		end
	end
	return judge
end

-- Judges the listings of the result and, while the constraint of the request leaves fewer
-- than its limit, the next ones of the search. Returns how many were fetched in all and
-- whether the search ran out of them, or nil twice and the error.
local function judge_until_limit(judge, result, request, fetch_more)
	local listings, fetched = result.listings, #result.listings
	while true do
		local ok, reason = pcall(judge.add, listings)
		if not ok then
			return nil, evaluation_failure(reason)
		elseif not request.constraints or #judge.kept >= request.limit then
			return fetched, false
		end
		-- Out of any pcall, which would hide a Ctrl-C.
		local err
		listings, err = fetch_more()
		if not listings then
			return nil, nil, err
		elseif #listings == 0 then
			return fetched, true
		end
		fetched = fetched + #listings
	end
end

-- Judges what trade_search.run() found in the build, for the request of the search.
-- `fetch_more` is the function that run() returned with the result.
-- Returns the league, the listings that are not dropped, best first, the `url` of the last
-- search that has any of them and the `counts`: how many that search `found`, how many were
-- fetched to be judged, how many were dropped by reason and whether the list is `complete`.
-- Or returns nil and the error. Each listing gains `gainPercent`, `changes` and, if there is
-- any, `unmet`. One that was changed before it was judged has what changed in `adjusted`; its
-- `item` is still the one on sale. When its runes or sockets changed, `withoutRunes` has its
-- `gainPercent` with those it has for sale and, with a constraint, whether it `keepsConstraint`.
-- With a constraint, the listings that break it are dropped too and others are fetched in
-- their place. Those over the limit are dropped as `overLimit`, and `searchWarnings` says
-- when there are fewer because the search has no more.
-- The constraint and `gainPercent` leave Runic Ward out unless the request includes it;
-- `changes` never does.
function evaluation.judge(build, result, request, fetch_more)
	local weights, weights_err = trade_query.resolve_weights(request.statWeights)
	if not weights then
		return nil, weights_err
	end
	local ok, judge = pcall(new_judge, build, request, weights)
	if not ok then
		return evaluation_failure(judge)
	end
	local fetched, ran_out, judge_err = judge_until_limit(judge, result, request, fetch_more)
	if not fetched then
		return nil, judge_err
	end
	local kept, dropped = judge.kept, judge.dropped
	table.sort(kept, comes_before)
	while request.constraints and #kept > request.limit do
		table.remove(kept)
		dropped.overLimit = dropped.overLimit + 1
	end
	local warning = ran_out and "the site returned no more listings for the search: with the constraint '"
		.. request.constraints .. "', " .. #kept .. " of the " .. request.limit .. " asked for are left"
	local listings = tablex.imap(function(entry)
		return entry.listing
	end, kept)
	local source = trade_search.take_source(result, listings)
	return {
		league = result.league,
		url = source.url,
		counts = { found = source.found, fetched = fetched, complete = result.complete, dropped = dropped },
		listings = listings,
		searchWarnings = warning and { warning } or nil,
	}
end

return evaluation
