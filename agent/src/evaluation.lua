-- Judges the listings of a search in the build: equips each one through PoB's what-if
-- calculator and tells what changes. The build itself stays as it is.
-- luacheck: globals new
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local constraints = require("constraints")
local finally = require("finally")
local runes = require("runes")
local stats = require("stats")
local trade_query = require("trade_query")
local trade_search = require("trade_search")

local evaluation = {}

-- Whether the output asks for more of the attribute than the build has.
local function lacks(attribute)
	return function(output)
		return (output["Req" .. attribute] or 0) > (output[attribute] or 0)
	end
end

-- What the build has to meet, in the order they are printed.
local requirements = {
	{ name = "Spirit", unmet = function(output)
		return (output.SpiritUnreserved or 0) < 0
	end },
	{ name = "Strength", unmet = lacks("Str") },
	{ name = "Dexterity", unmet = lacks("Dex") },
	{ name = "Intelligence", unmet = lacks("Int") },
}

-- A stand-in for a table: the given fields and, for the others, those of the table.
local function with_fields(original, fields)
	return setmetatable(fields, { __index = original })
end

-- A stand-in for the build where nothing gives Runic Ward. An override of 0 would not do:
-- PoB still adds what each piece of armour has.
local function without_runic_ward(build)
	local mods = new("ModList"):ModList()
	mods:AddList(build.configTab.modList)
	mods:NewMod("Ward", "MORE", -100, "Runic Ward left out")
	return with_fields(build, { configTab = with_fields(build.configTab, { modList = mods }) })
end

-- Runs PoB's calculator. Returns its output and the environment it came from, which the
-- calculator keeps to itself: the first one that it passes to calcs.perform. The others
-- are of the skills in Full DPS.
local function calculate(calcs, calculator, override)
	local perform = calcs.perform
	local env
	calcs.perform = function(performed, ...)
		env = env or performed
		return perform(performed, ...)
	end
	local output = finally(function()
		return calculator(override)
	end, function()
		calcs.perform = perform
	end)
	return output, env
end

-- The output with what `stats` prints and only PoB's calcs.buildOutput adds, computed as
-- there: the sums of increases and, when no skill is in Full DPS, its zeros.
local function complete_output(output, env)
	local tree = { source = "Tree" }
	local function increased(config, ...)
		return env.modDB:Sum("INC", config, ...)
	end
	return with_fields(output, {
		SkillDPS = output.SkillDPS or {},
		FullDPS = output.FullDPS or 0,
		FullDotDPS = output.FullDotDPS or 0,
		["Spec:LifeInc"] = increased(nil, "Life"),
		["Spec:ManaInc"] = increased(tree, "Mana"),
		["Spec:ArmourInc"] = increased(tree, "Armour", "ArmourAndEvasion"),
		["Spec:EvasionInc"] = increased(tree, "Evasion", "ArmourAndEvasion"),
		["Spec:EnergyShieldInc"] = increased(tree, "EnergyShield"),
	})
end

-- The stats of the build with the override, or as it is without one, and PoB's output.
local function read_stats(build, calculator, override)
	local output, env = calculate(build.calcsTab.calcs, calculator, override)
	local calcs_tab = with_fields(build.calcsTab, { mainOutput = complete_output(output, env), mainEnv = env })
	return stats.from_build(with_fields(build, { calcsTab = calcs_tab })), output
end

local function unmet_requirements(before, after)
	local names = {}
	for _, requirement in ipairs(requirements) do
		if requirement.unmet(after) and not requirement.unmet(before) then
			names[#names + 1] = requirement.name
		end
	end
	return #names > 0 and names or nil
end

-- PoB's item for the listing, or nil and why it is dropped.
local function read_item(build, slot, text)
	local ok, item = pcall(function()
		return new("Item"):Item(text)
	end)
	if not ok or not item.base then
		return nil, "unparsed"
	elseif not build.itemsTab:IsItemValidForSlot(item, slot) then
		return nil, "wrongSlot"
	end
	return item
end

-- Whether a judged listing comes before another: by gain, then in the site's order. One
-- whose gain is not a number (nan) comes after all that have one.
local function comes_before(a, b)
	local left, right = a.listing.gainPercent, b.listing.gainPercent
	local left_is_nan, right_is_nan = left ~= left, right ~= right
	if left_is_nan ~= right_is_nan then
		return right_is_nan
	elseif not left_is_nan and left ~= right then
		return left > right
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
	local calculator = build.calcsTab:GetMiscCalculator()
	local before, output_before = read_stats(build, calculator)
	-- The score and the constraints need calculations of their own only to leave Runic Ward out.
	local compared_calculator, compared_before = calculator, output_before
	if not request.includeRunicWard then
		compared_calculator, compared_before = build.calcsTab.calcs.getMiscCalculator(without_runic_ward(build))
	end
	-- PoB's trade pane, only for the functions of its score, which read nothing else of it.
	-- Its constructor is left out on purpose: it changes the build's items tab.
	local pane = new("TradeQuery")
	pane.statSortSelectionList = weights

	local items_tab = build.itemsTab
	local equipped = items_tab.items[items_tab.slots[request.slot].selItemId]

	-- The listing judged, or nil and why it is dropped.
	local function judge_listing(listing)
		local item, reason = read_item(build, request.slot, listing.item)
		if not item then
			return nil, reason
		end
		local adjusted = adjustment.apply(item, equipped) or {}
		local override = { repSlotName = request.slot, repItem = item }
		-- Without the stats to print, which only the way that counts needs.
		local function judge_item()
			local compared_after = compared_calculator(override)
			local details = pane:ComputeStatDetails(compared_before, compared_after)
			return {
				gain = pane:GetResultScorePercent({ statDetails = details }),
				shortfall = request.constraints
					and constraints.shortfall(request.constraints, compared_before, compared_after) or 0,
			}
		end
		local changed, judgement, listed_judgement
		if request.runes == "listed" or not adjustment.can_change(item) then
			judgement = judge_item()
		else
			changed, judgement, listed_judgement = runes.fit(items_tab, item, equipped, request.runes, judge_item)
		end
		if judgement.shortfall > 0 then
			return nil, "constraint"
		end
		local after, output_after = read_stats(build, calculator, override)
		tablex.update(adjusted, changed or {})
		local judged = tablex.merge(listing, {
			adjusted = next(adjusted) and adjusted or nil,
			gainPercent = judgement.gain,
			changes = stats.changes(before, after),
			unmet = unmet_requirements(output_before, output_after),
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
