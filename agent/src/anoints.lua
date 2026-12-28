-- Ranks the anoints of the item in a slot by what they add to the build, and gives the recipe
-- of each. The build itself stays as it is: each candidate is judged as a change to the item in
-- memory, as `simulate` does.
-- luacheck: globals new
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local checks = require("checks")
local constraints = require("constraints")
local finally = require("finally")
local items = require("items")
local runes = require("runes")
local saved_result = require("saved_result")
local stats = require("stats")
local trade_query = require("trade_query")

local anoints = {}

local invalid = checks.invalid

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

-- The slot that the request names, as `trade` names them, or nil and the error.
local function find_slot(items_tab, name)
	local names = {}
	for _, slot in ipairs(items_tab.orderedSlots) do
		if slot.shown() then
			if slot.slotName == name then
				return slot
			end
			names[#names + 1] = slot.slotName
		end
	end
	return invalid("unknown 'slot' '" .. name .. "', or not one that the build has; slots: "
		.. table.concat(names, ", "))
end

-- The item of the listing as `trade` judged it, or nil and the error.
local function listed_item(items_tab, listing)
	local item = items.read(listing.item)
	if not item then
		return saved_result.invalid("PoB cannot read the item of 'listing'")
	end
	local adjusted = listing.adjusted or {}
	local message = adjusted.anoint and adjustment.set_anoints(item, adjusted.anoint)
	if not message and adjusted.runes then
		local _, runes_message = runes.set(items_tab, item, adjusted.runes.after, "listing.adjusted.runes.after")
		message = runes_message
	end
	if message then
		return saved_result.invalid("the item of 'listing' cannot have what was adjusted: " .. message)
	end
	item.quality = adjusted.quality and adjusted.quality.after or item.quality
	return items.reread(item)
end

-- Whether a candidate comes before another: by gain, then by name. One whose gain is not a
-- number (nan) comes after all that have one.
local function comes_before(a, b)
	local left, right = a.gainPercent, b.gainPercent
	local left_is_nan, right_is_nan = left ~= left, right ~= right
	if left_is_nan ~= right_is_nan then
		return right_is_nan
	elseif not left_is_nan and left ~= right then
		return left > right
	end
	return a.node.dn < b.node.dn
end

-- The candidates: every notable passive of the tree with a recipe that is not allocated. A
-- passive that the item has now stays in, even if the tree allocates it too.
local function candidates_of(build, target)
	local current = {}
	for _, name in ipairs(adjustment.anoints(target)) do
		current[name:lower()] = true
	end
	local candidates = {}
	for _, node in pairs(build.spec.tree.notableMap) do
		if node.recipe and #node.recipe > 0 then
			local allocated = build.spec.allocNodes[node.id]
			if not allocated or allocated.isGrantedPassive or current[node.dn:lower()] then
				candidates[#candidates + 1] = node
			end
		end
	end
	table.sort(candidates, function(a, b)
		return a.dn < b.dn
	end)
	return candidates
end

-- The item of the request, or the one in the slot, that the anoints apply to; and the warnings.
local function target_item(build, slot, request, warnings)
	local items_tab = build.itemsTab
	local equipped = items_tab.items[slot.selItemId]
	local item, listing_error
	if request.item then
		item = items.read(request.item)
		if not item then
			return invalid("PoB cannot read the item in 'item'")
		end
	elseif request.listing then
		item, listing_error = listed_item(items_tab, request.listing)
		if not item then
			return nil, listing_error
		end
	elseif not equipped then
		return invalid("'slot' '" .. slot.slotName .. "' has no item to anoint")
	else
		item = equipped
	end
	if (request.item or request.listing) and not items_tab:IsItemValidForSlot(item, slot.slotName) then
		return invalid("'slot' '" .. slot.slotName .. "' does not take " .. item.name)
	end
	if adjustment.anoint_limit(item) == 0 then
		return invalid("'slot' '" .. slot.slotName .. "' has " .. item.name .. ", which cannot be anointed")
	end
	local lock = adjustment.lock_of(item)
	if lock then
		table.insert(warnings, item.name .. " is " .. lock
			.. ": the game does not allow it, so it cannot be changed")
	end
	return item
end

local function rank(build, request, slot, target, weights)
	local compared_calculator, compared_before = build.calcsTab.calcs.getMiscCalculator(without_runic_ward(build))
	local pane = new("TradeQuery")
	pane.statSortSelectionList = weights
	local ranked = {}
	local work = items.reread(target)
	for _, node in ipairs(candidates_of(build, target)) do
		adjustment.set_anoints(work, { node.dn })
		local item = items.reread(work)
		local after = compared_calculator({ repSlotName = slot.slotName, repItem = item })
		local details = pane:ComputeStatDetails(compared_before, after)
		local gain = pane:GetResultScorePercent({ statDetails = details })
		local shortfall = request.constraints
			and constraints.shortfall(request.constraints, compared_before, after) or 0
		if shortfall == 0 then
			ranked[#ranked + 1] = { node = node, gainPercent = gain }
		end
	end
	table.sort(ranked, comes_before)
	return ranked
end

local function entries_of(build, request, slot, target, ranked)
	local calculator = build.calcsTab:GetMiscCalculator()
	local before = read_stats(build, calculator)
	local entries = {}
	for index = 1, math.min(request.limit, #ranked) do
		local node = ranked[index].node
		local item = items.reread(target)
		adjustment.set_anoints(item, { node.dn })
		item = items.reread(item)
		local after = read_stats(build, calculator, { repSlotName = slot.slotName, repItem = item })
		entries[index] = {
			name = node.dn,
			recipe = tablex.copy(node.recipe),
			stats = table.concat(node.stats or {}, "\n"),
			gainPercent = ranked[index].gainPercent,
			changes = stats.changes(before, after),
		}
	end
	return entries
end

local function run(build, request)
	local weights, weights_err = trade_query.resolve_weights(request.statWeights)
	if not weights then
		return nil, weights_err
	end
	local slot, slot_err = find_slot(build.itemsTab, request.slot)
	if not slot then
		return nil, slot_err
	end
	local warnings = {}
	local target, target_err = target_item(build, slot, request, warnings)
	if not target then
		return nil, target_err
	end
	local ranked = rank(build, request, slot, target, weights)
	local result = {
		slot = slot.slotName,
		anoints = entries_of(build, request, slot, target, ranked),
	}
	if #warnings > 0 then
		result.warnings = warnings
	end
	return result
end

-- Ranks the anoints of the slot in the request and returns them, with the recipe, the text of
-- the passive, the gain and the changes of each, or nil and the error.
function anoints.run(build, request)
	local ok, result, err = pcall(run, build, request)
	if not ok then
		return nil, { code = "anoints_failed", message = "could not rank the anoints: " .. tostring(result) }
	end
	return result, err
end

return anoints
