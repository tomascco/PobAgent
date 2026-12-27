-- Judges the listings of a search in the build: equips each one through PoB's what-if
-- calculator and tells what changes. The build itself stays as it is.
-- luacheck: globals new
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local finally = require("finally")
local stats = require("stats")
local trade_query = require("trade_query")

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

-- The listings that can be equipped, judged and in order, and how many were dropped by
-- reason. `weights` are PoB's entries for the stats of the score.
local function judge_listings(build, listings, request, weights)
	local calculator = build.calcsTab:GetMiscCalculator()
	local before, output_before = read_stats(build, calculator)
	-- The score needs calculations of its own only to leave Runic Ward out.
	local score_base = output_before
	local score_calculator
	if not request.includeRunicWard then
		score_calculator, score_base = build.calcsTab.calcs.getMiscCalculator(without_runic_ward(build))
	end
	-- PoB's trade pane, only for the functions of its score, which read nothing else of it.
	-- Its constructor is left out on purpose: it changes the build's items tab.
	local pane = new("TradeQuery")
	pane.statSortSelectionList = weights

	local items_tab = build.itemsTab
	local equipped = items_tab.items[items_tab.slots[request.slot].selItemId]
	local judged, dropped = {}, { unparsed = 0, wrongSlot = 0 }
	for position, listing in ipairs(listings) do
		local item, reason = read_item(build, request.slot, listing.item)
		if item then
			local adjusted = adjustment.apply(item, equipped)
			local override = { repSlotName = request.slot, repItem = item }
			local after, output_after = read_stats(build, calculator, override)
			local score_after = score_calculator and score_calculator(override) or output_after
			local details = pane:ComputeStatDetails(score_base, score_after)
			judged[#judged + 1] = {
				position = position,
				listing = tablex.merge(listing, {
					adjusted = adjusted,
					gainPercent = pane:GetResultScorePercent({ statDetails = details }),
					changes = stats.changes(before, after),
					unmet = unmet_requirements(output_before, output_after),
				}, true),
			}
		else
			dropped[reason] = dropped[reason] + 1
		end
	end
	table.sort(judged, comes_before)
	return tablex.imap(function(entry)
		return entry.listing
	end, judged), dropped
end

-- Judges what trade_search.run() found in the build, for the request of the search.
-- Returns the result with only the listings that can be equipped, best first, and with how
-- many were dropped by reason in `counts.dropped`; or nil and the error. Each listing gains
-- `gainPercent`, `changes` and, if there is any, `unmet`. One that was changed before it was
-- judged has what changed in `adjusted`; its `item` is still the one on sale.
function evaluation.judge(build, result, request)
	local weights, weights_err = trade_query.resolve_weights(request.statWeights)
	if not weights then
		return nil, weights_err
	end
	local ok, listings, dropped = pcall(judge_listings, build, result.listings, request, weights)
	if not ok then
		return nil, { code = "evaluation_failed", message = "could not judge the listings in the build: "
			.. tostring(listings) }
	end
	return tablex.merge(result, {
		listings = listings,
		counts = tablex.merge(result.counts, { dropped = dropped }, true),
	}, true)
end

return evaluation
