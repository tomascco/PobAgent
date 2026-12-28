-- Changes the items of the loaded build in memory, all together, and tells what changes in its
-- stats. PoB's what-if calculator does not fit: it replaces only one item. Its functions for the
-- GUI are used only as far as a build that was saved with the changes would load the same.
-- luacheck: globals wipeGlobalCache
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local checks = require("checks")
local items = require("items")
local requirements = require("requirements")
local runes = require("runes")
local saved_result = require("saved_result")
local stats = require("stats")

local simulation = {}

local invalid = checks.invalid

-- What PoB takes for granted while it loads a build, before it knows the passive skills.
local flags_while_loading = {
	giantsBlood = true, instrumentsOfPower = true, lordOfTheWilds = true, arcaneArchery = true,
}

-- The slot that the change names, as `trade` names them, or nil and the error. A socket is there
-- only while the tree or the item that it is in has it.
local function find_slot(items_tab, name, place)
	local names = {}
	for _, slot in ipairs(items_tab.orderedSlots) do
		if slot.shown() then
			if slot.slotName == name then
				return slot
			end
			names[#names + 1] = slot.slotName
		end
	end
	return invalid("unknown '" .. place .. ".slot' '" .. name .. "', or not one that the build has; slots: "
		.. table.concat(names, ", "))
end

-- Whether another slot has the same item: PoB lets one be in two.
local function is_shared(items_tab, slot)
	return tablex.find_if(items_tab.orderedSlots, function(other)
		return other ~= slot and other.selItemId == slot.selItemId
	end) ~= nil
end

-- Puts the item in the slot, or takes out the one there when it is nil. One with the `id` of the
-- item in the slot takes its place, and keeps the skills that it grants with their supports.
local function wear(build, slot, item)
	if item then
		build.itemsTab:AddItem(item, true)
	end
	if item and item.id == slot.selItemId then
		if slot.nodeId then
			build.spec:BuildClusterJewelGraphs()
		end
	else
		slot:SetSelItemId(item and item.id or 0)
	end
	for index, socket in ipairs(slot.jewelSocketList) do
		socket.inactive = index > (item and item.jewelSocketCount or 0)
	end
end

-- What `applied` tells of an item, besides its name.
local function details_of(item)
	return {
		quality = item.quality or 0,
		sockets = item.itemSocketCount,
		runes = runes.of(item),
		anoints = adjustment.anoints(item),
	}
end

-- Adds to the entry what is not the same in the details, before and after.
local function add_differences(entry, before, after)
	for name, value in pairs(before) do
		local same = value == after[name]
		if type(value) == "table" then
			same = tablex.compare_no_order(value, after[name])
		end
		if not same then
			entry[name] = { before = value, after = after[name] }
		end
	end
end

-- The item of the listing as `trade` judged it, or nil and the error.
local function listed_item(items_tab, listing, place)
	local item = items.read(listing.item)
	if not item then
		return saved_result.invalid("PoB cannot read the item of '" .. place .. ".listing'")
	end
	local adjusted = listing.adjusted or {}
	local before = details_of(item)
	local message = adjusted.anoint and adjustment.set_anoints(item, adjusted.anoint)
	if not message and adjusted.runes then
		local _, runes_message = runes.set(items_tab, item, adjusted.runes.after, "adjusted.runes.after")
		message = runes_message
	end
	if message then
		return saved_result.invalid("the item of '" .. place .. ".listing' cannot have what was adjusted: " .. message)
	end
	item.quality = adjusted.quality and adjusted.quality.after or item.quality
	return items.reread(item), before
end

-- What the functions below take as `step` is one change being made. It has:
-- - `build`, and `warnings`, the list that they add to;
-- - `change`, that of the request, and `place`, where the request has it;
-- - `entry`, what `applied` tells of the change;
-- - `outcomes`, by slot, what the changes so far left in it. After one that put an item there or
--   took it out, `is_replaced` is true. Unless the slot was left empty, `item` is the name of the item
--   and `place` that of the change that put it there or, when it is not new, of the first that
--   edited it.

-- The name of a gem as PoB writes it.
local function gem_name(gem)
	return gem.nameSpec or (gem.gemData and gem.gemData.name) or (gem.grantedEffect and gem.grantedEffect.name) or ""
end

local function same_gem_name(left, right)
	return left:lower() == right:lower()
end

-- The names that the gems of the active skill set have, sorted.
local function gem_names(skills_tab)
	local seen, names = {}, {}
	for _, group in ipairs(skills_tab.socketGroupList) do
		for _, gem in ipairs(group.gemList or {}) do
			local name = gem_name(gem)
			if name:match("%S") and not seen[name:lower()] then
				seen[name:lower()] = true
				names[#names + 1] = name
			end
		end
	end
	table.sort(names, function(left, right)
		return left:lower() < right:lower()
	end)
	return names
end

-- The gems of a socket group as a text, to tell the groups apart.
local function group_text(group)
	local names = {}
	for _, gem in ipairs(group.gemList or {}) do
		names[#names + 1] = gem_name(gem)
	end
	return table.concat(names, ", ")
end

local function group_has_gem(group, name)
	for _, gem in ipairs(group.gemList or {}) do
		if same_gem_name(gem_name(gem), name) then
			return true
		end
	end
	return false
end

-- The gem of the change and its group, or nil and the error.
local function find_gem(step)
	local skills_tab, change, place = step.build.skillsTab, step.change, step.place
	local wanted = change.gem
	local groups = {}
	for _, group in ipairs(skills_tab.socketGroupList) do
		if group_has_gem(group, wanted) then
			groups[#groups + 1] = group
		end
	end
	if #groups == 0 then
		local names = gem_names(skills_tab)
		return invalid("unknown gem '" .. wanted .. "' in '" .. place .. ".gem'; gems the build has: "
			.. (#names > 0 and table.concat(names, ", ") or "none"))
	end
	if change["in"] then
		local matching = {}
		for _, group in ipairs(groups) do
			if group_has_gem(group, change["in"]) then
				matching[#matching + 1] = group
			end
		end
		if #matching == 0 then
			local descriptions = tablex.imap(group_text, groups)
			return invalid("no gem '" .. change["in"] .. "' in a group with '" .. wanted .. "' in '" .. place
				.. ".in'; groups with '" .. wanted .. "': " .. table.concat(descriptions, " | "))
		end
		groups = matching
	end
	if #groups > 1 then
		local descriptions = tablex.imap(group_text, groups)
		return invalid("'" .. place .. ".gem' '" .. wanted .. "' is in more than one group; use 'in' to choose one: "
			.. table.concat(descriptions, " | "))
	end
	local group, found = groups[1], nil
	for _, gem in ipairs(group.gemList or {}) do
		if same_gem_name(gem_name(gem), wanted) then
			if found then
				return invalid("'" .. place .. ".gem' '" .. wanted .. "' is in the same group more than once: "
					.. group_text(group))
			end
			found = gem
		end
	end
	return found, group
end

-- What `applied` tells of a gem, besides its name.
local function gem_details(gem)
	return {
		level = gem.level,
		quality = gem.quality or 0,
		enabled = gem.enabled == true,
	}
end

-- Changes the gem of the step and fills in its entry. Returns true or nil and the error.
local function apply_gem(step)
	local skills_tab, change, entry = step.build.skillsTab, step.change, step.entry
	local gem, group = find_gem(step)
	if not gem then
		return nil, group
	end
	local before = gem_details(gem)
	if change.level ~= nil then
		gem.level = change.level
	end
	if change.quality ~= nil then
		gem.quality = change.quality
	end
	if change.enabled ~= nil then
		gem.enabled = change.enabled
	end
	skills_tab:ProcessSocketGroup(group)
	entry.gem = gem_name(gem)
	add_differences(entry, before, gem_details(gem))
	return true
end

-- The names of the passive skills in the `anoints` of the change, as the tree writes them, or nil
-- and the error. Warns of those that have no recipe.
local function find_passives(step)
	local notables = step.build.spec.tree.notableMap
	local found = {}
	for position, name in ipairs(step.change.anoints) do
		local passive = notables[name:lower()]
		if not passive then
			return invalid("unknown notable passive '" .. name .. "' in '" .. step.place .. ".anoints["
				.. position - 1 .. "]'")
		end
		if not passive.recipe or #passive.recipe == 0 then
			table.insert(step.warnings, "'" .. step.place .. ".anoints' has " .. passive.dn
				.. ", which has no recipe: the game does not allow it")
		end
		found[position] = passive.dn
	end
	return found
end

-- Takes out and adds the mods that the change names, and writes their lines in the entry. Returns
-- the item with them, or nil and the error.
local function change_mods(step, item)
	local change, place, entry = step.change, step.place, step.entry
	for position, text in ipairs(change.removeMods or {}) do
		local line, reason = items.remove_mod(item, text)
		if not line then
			return invalid("'" .. text .. "' in '" .. place .. ".removeMods[" .. position - 1 .. "]' " .. reason)
		end
		entry.removedMods = entry.removedMods or {}
		table.insert(entry.removedMods, line)
	end
	for position, text in ipairs(change.addMods or {}) do
		local line = items.add_mod(item, text)
		if not line then
			return invalid("PoB does not understand '" .. text .. "' in '" .. place .. ".addMods[" .. position - 1
				.. "]' as a mod")
		end
		entry.addedMods = entry.addedMods or {}
		table.insert(entry.addedMods, line)
	end
	return items.reread(item)
end

local function has_edits(change)
	return (change.addMods or change.removeMods or change.quality or change.anoints or change.runes) ~= nil
end

-- Edits the item as the change says, and writes in the entry the lines of the mods. Returns the
-- item with the edits, or nil and the error.
local function edit(step, item)
	local build, change, place = step.build, step.change, step.place
	if change.addMods or change.removeMods then
		local changed, mods_err = change_mods(step, item)
		if not changed then
			return nil, mods_err
		end
		item = changed
	end
	if change.quality then
		if not item.base.quality then
			return invalid("'" .. place .. ".quality' does not go with " .. item.name .. ", which has no quality")
		end
		item.quality = change.quality
	end
	if change.anoints then
		local passives, passives_err = find_passives(step)
		if not passives then
			return nil, passives_err
		end
		local message = adjustment.set_anoints(item, passives)
		if message then
			return invalid("'" .. place .. ".anoints' does not go with " .. item.name .. ": " .. message)
		end
	end
	if change.runes then
		local kept, message = runes.set(build.itemsTab, item, change.runes, place .. ".runes")
		if not kept then
			return invalid(message)
		end
		if #kept > 0 then
			table.insert(step.warnings, item.name .. " keeps what is bound to its sockets, besides '" .. place .. ".runes': "
				.. table.concat(kept, ", "))
		end
	end
	return items.reread(item)
end

-- The item that the change leaves in its slot, given the one there, and its details before it
-- was changed. Or nil and the error.
local function make_item(step, slot, worn)
	local build, change, place = step.build, step.change, step.place
	if change.item then
		local item = items.read(change.item)
		if not item then
			return invalid("PoB cannot read the item in '" .. place .. ".item'")
		end
		return item, details_of(item)
	elseif change.listing then
		return listed_item(build.itemsTab, change.listing, place)
	elseif not worn then
		return invalid("'" .. place .. ".slot' '" .. slot.slotName .. "' has no item to change")
	end
	local item = items.reread(worn)
	if is_shared(build.itemsTab, slot) then
		item.id = nil
	end
	return item, details_of(item)
end

local function misfit(outcome, slot, when)
	return invalid("'" .. outcome.place .. ".slot' '" .. slot.slotName .. "' does not take " .. outcome.item .. when)
end

-- Whether what a change equipped in the slot, if any did, fits there. Or nil and the error.
local function check_fit(items_tab, outcomes, slot)
	local outcome = outcomes[slot.slotName]
	if outcome and outcome.item and outcome.is_replaced
		and not (slot.shown() and items_tab:IsItemValidForSlot(items_tab.items[slot.selItemId], slot.slotName)) then
		return misfit(outcome, slot, "")
	end
	return true
end

-- Makes the change of the step and fills in its entry. Returns the slot, or nil and the error.
local function apply(step)
	local build, change, place, entry, outcomes = step.build, step.change, step.place, step.entry, step.outcomes
	local items_tab = build.itemsTab
	local slot, slot_err = find_slot(items_tab, change.slot, place)
	if not slot then
		return nil, slot_err
	end
	entry.slot = slot.slotName
	local worn = items_tab.items[slot.selItemId]
	local new_item = change.item or change.listing
	if change.empty or new_item then
		-- The last chance to check what an earlier change equipped here.
		local fits, fit_err = check_fit(items_tab, outcomes, slot)
		if not fits then
			return nil, fit_err
		end
	end
	if change.empty then
		if not worn then
			return invalid("'" .. place .. ".slot' '" .. slot.slotName .. "' has no item to take out")
		end
		entry.replaced = worn.name
		wear(build, slot, nil)
		outcomes[slot.slotName] = { is_replaced = true }
		return slot
	end

	local item, before = make_item(step, slot, worn)
	if not item then
		return nil, before
	end
	if has_edits(change) then
		local lock = adjustment.lock_of(item)
		if lock then
			table.insert(step.warnings, "'" .. place .. "' changes " .. item.name .. ", which is " .. lock
				.. ": the game does not allow it")
		end
		local edited, edit_err = edit(step, item)
		if not edited then
			return nil, edit_err
		end
		item = edited
	end
	if new_item then
		-- Not an error, since many real items have such lines. After the edits, which can take them out.
		local unread = items.unread_lines(item)
		if #unread > 0 then
			table.insert(step.warnings, "PoB does not understand, and does not count, these lines of " .. item.name
				.. " in '" .. place .. (change.item and ".item" or ".listing") .. "': " .. table.concat(unread, " | "))
		end
		entry.replaced = worn and worn.name
	end
	if change.listing then
		entry.listing = { seller = change.listing.seller, price = change.listing.price }
	end
	entry.item = item.name
	add_differences(entry, before, details_of(item))
	wear(build, slot, item)
	if new_item or not outcomes[slot.slotName] then
		outcomes[slot.slotName] = { place = place, item = item.name, is_replaced = new_item ~= nil }
	end
	return slot
end

-- The slots in use, each with its `slot` and `item` and whether the item `fits` there.
local function slots_in_use(items_tab)
	local used = {}
	for _, slot in ipairs(items_tab.orderedSlots) do
		local item = items_tab.items[slot.selItemId]
		if item and slot.shown() then
			used[#used + 1] = { slot = slot, item = item, fits = items_tab:IsItemValidForSlot(item, slot.slotName) }
		end
	end
	return used
end

-- Takes out what PoB would not equip any more when it loads the build with the changes, such as
-- the shield beside a bow, and calculates the build as it does then.
local function recalculate(build)
	local items_tab = build.itemsTab
	for _, slot in ipairs(items_tab.orderedSlots) do
		local item = items_tab.items[slot.selItemId]
		if item and not items_tab:IsItemValidForSlot(item, slot.slotName, nil, flags_while_loading) then
			slot:SetSelItemId(0)
		end
	end
	-- What PoB remembers of the last calculation, by which it takes out other items than on a load.
	items_tab.lastWeaponFlagState, items_tab.activeItemSet.charmLimit = nil, nil
	wipeGlobalCache()
	build.calcsTab:BuildOutput()
end

-- Why PoB does not count some items that it leaves in their slots, by the name of the slot: charms
-- in a slot that is not active or over the limit, and jewels over the limit of their kind. In both
-- cases the first ones up to the limit count. It means nothing for a slot that is not shown.
local function idle_items(build)
	local calcs, items_tab = build.calcsTab, build.itemsTab
	local charm_limit = calcs.mainOutput.CharmLimit or 0
	local charms, reasons = 0, {}
	for _, slot in ipairs(items_tab.orderedSlots) do
		local name, item = slot.slotName, items_tab.items[slot.selItemId]
		if item and item.type == "Charm" then
			if not slot.active then
				reasons[name] = "'" .. name .. "' is not active in the build"
			elseif charms >= charm_limit then
				reasons[name] = "'" .. name .. "' is over the limit of charms in use, " .. charm_limit
			else
				charms = charms + 1
			end
		elseif item and slot.nodeId and item.limit and not calcs.mainEnv.player.itemList[name] then
			reasons[name] = "'" .. name .. "' is over the limit of such jewels, " .. item.limit
		end
	end
	return reasons
end

-- Whether the slot is gone or was left without an item.
local function is_out(items_tab, slot)
	return not (slot.shown() and items_tab.items[slot.selItemId])
end

-- Warns of the items that do not count with the changes: those that a change put in a slot or
-- edited there, and those that were there before and counted. `idle_before` and `idle` are what
-- idle_items() returned before and after the changes.
local function warn_of_idle_items(items_tab, outcomes, idle_before, idle, warnings)
	for _, slot in ipairs(items_tab.orderedSlots) do
		local name, outcome = slot.slotName, outcomes[slot.slotName]
		if idle[name] and slot.shown() then
			if outcome then
				table.insert(warnings, outcome.item .. " does not count: " .. idle[name])
			elseif not idle_before[name] then
				table.insert(warnings, items_tab.items[slot.selItemId].name .. " no longer counts: " .. idle[name])
			end
		end
	end
end

-- Warns of the items that were there before the changes and that they leave without a place. One
-- that a change edited has a place here, since simulate() refuses the others.
local function warn_of_misfits(items_tab, used, outcomes, warnings)
	for _, before in ipairs(used) do
		local slot, outcome = before.slot, outcomes[before.slot.slotName]
		if not (outcome and outcome.is_replaced) then
			if is_out(items_tab, slot) then
				table.insert(warnings, before.item.name .. " no longer counts: with the changes it does not fit in '"
					.. slot.slotName .. "'")
			elseif before.fits and not items_tab:IsItemValidForSlot(items_tab.items[slot.selItemId], slot.slotName) then
				table.insert(warnings, before.item.name .. " still counts, but with the changes it does not fit in '"
					.. slot.slotName .. "'")
			end
		end
	end
end

local function simulate(build, changes)
	local items_tab = build.itemsTab
	local before, output_before = stats.from_build(build), build.calcsTab.mainOutput
	local used, idle_before = slots_in_use(items_tab), idle_items(build)
	local applied, warnings, outcomes, changed = {}, {}, {}, {}
	for position, change in ipairs(changes) do
		local entry = {}
		local step = {
			build = build, warnings = warnings, outcomes = outcomes,
			change = change, place = "changes[" .. position - 1 .. "]", entry = entry,
		}
		if change.gem then
			local ok, gem_err = apply_gem(step)
			if not ok then
				return nil, gem_err
			end
			applied[position] = entry
		else
			local slot, apply_err = apply(step)
			if not slot then
				return nil, apply_err
			end
			applied[position] = entry
			changed[#changed + 1] = slot
		end
	end
	-- After all the changes, since what fits in some slots depends on the item in another.
	for _, slot in ipairs(changed) do
		local fits, fit_err = check_fit(items_tab, outcomes, slot)
		if not fits then
			return nil, fit_err
		end
	end

	recalculate(build)
	for _, slot in ipairs(changed) do
		local outcome = outcomes[slot.slotName]
		if outcome.item and is_out(items_tab, slot) then
			return misfit(outcome, slot, " with all the changes made")
		end
	end
	warn_of_misfits(items_tab, used, outcomes, warnings)
	warn_of_idle_items(items_tab, outcomes, idle_before, idle_items(build), warnings)
	return {
		changes = stats.changes(before, stats.from_build(build)),
		unmet = requirements.unmet(output_before, build.calcsTab.mainOutput),
		applied = applied,
		warnings = #warnings > 0 and warnings or nil,
	}
end

-- Makes the changes, from simulate_request.load(), in the loaded build, which stays with them.
-- Returns the stats that change and the requirements that the build stops meeting, as
-- evaluation.judge() does for a listing; `applied`, with what each change found and changed; and
-- the `warnings`, if there is any. Or returns nil and the error.
function simulation.run(build, changes)
	local ok, result, err = pcall(simulate, build, changes)
	if not ok then
		return nil, { code = "simulation_failed", message = "could not change the build: " .. tostring(result) }
	end
	return result, err
end

return simulation
