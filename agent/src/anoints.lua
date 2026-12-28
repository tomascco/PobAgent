-- Ranks the anoints of the item in a slot by what they add to the build, and gives the recipe
-- of each. The build itself stays as it is: each candidate is judged as a change to the item in
-- memory, as `simulate` does.
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local calculation = require("calculation")
local checks = require("checks")
local items = require("items")
local saved_result = require("saved_result")
local stats = require("stats")
local trade_query = require("trade_query")

local anoints = {}

local invalid = checks.invalid

-- The candidates: every notable passive of the tree with a recipe that is not allocated.
local function candidates_of(build)
	local candidates = {}
	for _, node in pairs(build.spec.tree.notableMap) do
		if node.recipe and #node.recipe > 0 and not build.spec.allocNodes[node.id] then
			candidates[#candidates + 1] = node
		end
	end
	table.sort(candidates, function(a, b)
		return a.dn < b.dn
	end)
	return candidates
end

-- The warning that the gains leave out the anoints of an item that can have several, since each
-- candidate takes the place of all of them. Or nil when it has none or takes only one.
local function replaced_warning(item)
	local current = adjustment.anoints(item)
	if #current > 0 and adjustment.anoint_limit(item) > 1 then
		return item.name .. " can have more than one anoint, but each one is ranked alone, in place of all that it has: "
			.. table.concat(current, ", ") .. ". The gains are lower than beside these; `simulate` takes several in 'anoints'"
	end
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
		item, listing_error = saved_result.listed_item(items_tab, request.listing, "listing")
		if not item then
			return nil, listing_error
		end
	elseif not equipped then
		return invalid("'slot' '" .. slot.slotName .. "' has no item to anoint")
	else
		item = equipped
	end
	local is_new = request.item or request.listing
	if is_new and not items_tab:IsItemValidForSlot(item, slot.slotName) then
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
	local unread = is_new and items.unread_warning(item, request.item and "item" or "listing")
	if unread then
		table.insert(warnings, unread)
	end
	local replaced = replaced_warning(item)
	if replaced then
		table.insert(warnings, replaced)
	end
	return item
end

local function rank(build, request, slot, target, weights)
	local judge = calculation.new_judge(build, weights, request.constraints)
	local ranked = {}
	local work = items.reread(target)
	for _, node in ipairs(candidates_of(build)) do
		adjustment.set_anoints(work, { node.dn })
		local item = items.reread(work)
		local judgement = judge.score({ repSlotName = slot.slotName, repItem = item })
		if judgement.shortfall == 0 then
			ranked[#ranked + 1] = { node = node, gainPercent = judgement.gain }
		end
	end
	table.sort(ranked, function(a, b)
		local order = calculation.gain_order(a.gainPercent, b.gainPercent)
		if order ~= nil then
			return order
		end
		return a.node.dn < b.node.dn
	end)
	return ranked, judge
end

local function entries_of(request, slot, target, ranked, judge)
	local before = judge.before
	local entries = {}
	for index = 1, math.min(request.limit, #ranked) do
		local node = ranked[index].node
		local item = items.reread(target)
		adjustment.set_anoints(item, { node.dn })
		item = items.reread(item)
		local after = judge.after({ repSlotName = slot.slotName, repItem = item })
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
	local slot, slot_err = items.find_slot(build.itemsTab, request.slot, "slot")
	if not slot then
		return nil, slot_err
	end
	local warnings = {}
	local target, target_err = target_item(build, slot, request, warnings)
	if not target then
		return nil, target_err
	end
	local ranked, judge = rank(build, request, slot, target, weights)
	local result = {
		slot = slot.slotName,
		anoints = entries_of(request, slot, target, ranked, judge),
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
