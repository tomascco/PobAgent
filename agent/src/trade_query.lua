-- Drives PoB's trade query generator for one slot of a loaded build and returns
-- the query with the weight of each mod. Nothing here reaches the network.
-- luacheck: globals data new LoadModule
local tablex = require("pl.tablex")
local jewels = require("jewels")
local mod_sources = require("mod_sources")
local runes = require("runes")
local uniques = require("uniques")

local trade_query = {}

-- The PoB data files that build() needs, for loader.data().
trade_query.files = mod_sources.files

-- PoB's group of mods for each kind.
local groups = {
	explicit = "Explicit",
	implicit = "Implicit",
	rune = "Rune",
	corrupted = "Corrupted",
}

local function failure(code, message)
	return nil, { code = code, message = message }
end

local function invalid(message)
	return failure("invalid_request", message)
end

-- The slots PoB's trade pane offers for the build and its generator can search,
-- with the item category of each. A socket of the tree is there only while it is allocated.
local function searchable_slots(items_tab, helpers)
	local names, categories = {}, {}
	for _, slot in ipairs(items_tab.orderedSlots) do
		local _, category = helpers.getTradeCategory(slot.slotName, items_tab.items[slot.selItemId])
		if category and slot.shown() then
			names[#names + 1] = slot.slotName
			categories[slot.slotName] = category
		end
	end
	return names, categories
end

-- The category of the item that the request asks for, as the generator's table names it, or
-- nil and the error.
local function requested_category(request, items_tab, helpers)
	local slot_names, categories = searchable_slots(items_tab, helpers)
	local sockets = tablex.filter(slot_names, function(name)
		return categories[name] == "Jewel"
	end)
	local category = categories[request.slot]
	if category == "Jewel" then
		return jewels.category(request, items_tab, sockets)
	elseif not category and request.slot:find("^Jewel %d+$") then
		return invalid("'slot' '" .. request.slot .. "' is not an allocated jewel socket; those in the build: "
			.. (#sockets > 0 and table.concat(sockets, ", ") or "none"))
	elseif not category then
		return invalid("unknown or unsupported 'slot' '" .. request.slot .. "'; slots: "
			.. table.concat(slot_names, ", "))
	end
	for _, field in ipairs({ "jewelType", "special" }) do
		if request[field] then
			return invalid("'" .. field .. "' is only for a jewel socket, not for '" .. request.slot .. "'")
		end
	end
	return category
end

-- The unique item that the request asks for by name, or nil and the error: the `name` and the
-- `base` that the site knows it by, and its item `category`.
local function requested_unique(request, items_tab, helpers)
	local item, name = uniques.find(request.unique)
	local problem
	if not item then
		problem = "unknown unique item '" .. request.unique .. "' in 'unique'"
	elseif not items_tab:IsItemValidForSlot(item, request.slot) then
		problem = "the unique item '" .. name .. "' in 'unique' does not fit '" .. request.slot .. "'"
	end
	if problem then
		return invalid(problem .. "; those for '" .. request.slot .. "': "
			.. table.concat(uniques.names_for(items_tab, request.slot), ", "))
	end
	local _, category = helpers.getTradeCategory(request.slot, item)
	return { name = name, base = item.baseName, category = category }
end

-- PoB's default weights, for the requests that have none.
function trade_query.default_weights()
	return { { stat = "FullDPS", weightMult = 1 }, { stat = "TotalEHP", weightMult = 0.5 } }
end

-- PoB's own entries for the requested stats: some carry a transform, for stats
-- where lower is better. Returns nil and the error for a stat that PoB does not know.
function trade_query.resolve_weights(requested)
	local known, names = {}, {}
	for _, entry in ipairs(data.powerStatList) do
		if entry.stat then
			known[entry.stat] = entry
			names[#names + 1] = entry.stat
		end
	end
	local weights = {}
	for position, weight in ipairs(requested) do
		local entry = known[weight.stat]
		if not entry then
			return invalid("unknown stat '" .. weight.stat .. "' in 'statWeights[" .. position - 1
				.. "].stat'; stats: " .. table.concat(names, ", "))
		end
		weights[position] = {
			stat = entry.stat,
			label = entry.label,
			transform = entry.transform,
			weightMult = weight.weightMult,
		}
	end
	return weights
end

local function unknown_mod(request, texts)
	for _, field in ipairs({ "requiredMods", "blockedMods" }) do
		for position, mod in ipairs(request[field] or {}) do
			if not texts[mod.tradeId] then
				return "unknown trade id '" .. mod.tradeId .. "' in '" .. field .. "[" .. position - 1
					.. "].tradeId'; find it with `pob-agent mods <text>`"
			end
		end
	end
end

-- Adds to the generator's table the mods it lacks for one category. PoB computes
-- the range of values of each, in a table of its own: what PoB already listed for
-- the category stays as it is, and so does its weight.
local function complete_table(generator, helpers, category, mod_files)
	local members = {}
	for _, member in ipairs(mod_sources.members_of_category[category] or { category }) do
		members[member] = true
	end
	local listed = generator.modData
	local found = {}
	for _, group in pairs(groups) do
		found[group] = {}
	end
	generator.modData = found
	mod_sources.each(mod_files, members, function(kind, hash, _, lines)
		local group = groups[kind]
		generator:ProcessMod({ type = group, tradeHashes = { [hash] = lines } }, nil, { [category] = true })
		local entry = found[group][tostring(hash)]
		if entry and not entry[category] then
			-- The site writes this mod with a number and the game without one ("Always
			-- Poison on Hit" is a chance of 100%), so there is no range in its text.
			local _, value = helpers.findTradeHash(table.concat(lines, " "))
			if value then
				entry[category] = { min = value, max = value }
			end
		end
	end)
	generator.modData = listed

	for group, entries in pairs(found) do
		for hash, entry in pairs(entries) do
			local known = listed[group][hash]
			if entry[category] and not (known and known[category]) then
				-- Under a key of its own, since PoB may list the mod for other categories.
				listed[group]["missing " .. hash] = entry
			end
		end
	end
end

-- The entries of a list whose text, given by `text_of`, is not about Runic Ward.
local function without_runic_ward(list, text_of)
	return tablex.filter(list, function(entry)
		return not text_of(entry):find("Runic Ward", 1, true)
	end)
end

-- Takes the mods about Runic Ward out of the weighted ones: PoB overrates what they add
-- to Total EHP. Returns whether there was any.
local function unweigh_runic_ward(generator, texts)
	local weighed = #generator.modWeights
	generator.modWeights = without_runic_ward(generator.modWeights, function(weight)
		return texts[weight.tradeModId]
	end)
	return #generator.modWeights < weighed
end

-- Takes Runic Ward out of the score of the current item, which gives the query its
-- minimum. FinishQuery gets a stand-in for the item with all that it reads of it, since
-- the build's own must not change.
local function unscore_runic_ward(generator, slot)
	local item = generator.itemsTab.items[slot.selItemId]
	if not item then
		return
	end
	local function line_text(mod_line)
		return mod_line.line
	end
	generator.itemsTab = { items = { [slot.selItemId] = {
		explicitModLines = without_runic_ward(item.explicitModLines, line_text),
		implicitModLines = without_runic_ward(item.implicitModLines, line_text),
	} } }
end

-- Raises the minimum weight of the query from what PoB asks for, half of the score of the
-- current item and so nothing for an empty slot, to what the two best mods add up to. The
-- weight of a listing is on the same scale: a mod adds its contribution to it at a middling
-- roll. So this asks for a listing about as good as one with those two mods, whatever the
-- build, the slot and the stats. It is only a place to start: trade_search goes up or down from it.
local function raise_minimum(generator, query)
	local group = query.stats[1]
	local start = 0
	-- FinishQuery left the mods ordered by contribution, and the query has the first ones.
	for index = 1, math.min(2, #group.filters) do
		start = start + generator.modWeights[index].meanStatDiff
	end
	group.value.min = math.max(group.value.min, start)
end

-- Leaves corrupted items out of the results. PoB's own option only decides whether the
-- corruption mods are weighed. The filter costs 3 of the site's limit of complexity, and
-- PoB stops adding mods with at least 4 left.
local function exclude_corrupted(query)
	local filters = query.filters
	filters.misc_filters = filters.misc_filters or { disabled = false, filters = {} }
	filters.misc_filters.filters.corrupted = { option = "false" }
end

-- Makes the generator weigh each passive of a Megalomaniac in place of the jewel in the
-- socket. PoB leaves that jewel in, and still compares with the build with a blank one, so it
-- would count in the weight of every passive.
local function weigh_passives_alone(context)
	local calculate = context.calcFunc
	context.calcFunc = function(override)
		if override.addNodes then
			override = { addNodes = override.addNodes, repSlotName = context.slot.slotName, repItem = context.testItem }
		end
		return calculate(override)
	end
end

-- Advances PoB's generator until it has weighed every mod. PoB does it once per frame and
-- drops an error raised in the coroutine, going on with the weights it has so far; here the
-- error is raised to the caller. Returns whether Runic Ward mods were left out.
local function weigh_mods(generator, slot, options, texts)
	local context = generator.calcContext
	weigh_passives_alone(context)
	repeat
		local ok, err = coroutine.resume(context.co, generator)
		if not ok then
			error(err, 0)
		end
	until coroutine.status(context.co) == "dead"
	local runic_ward_left_out = false
	if not options.includeRunicWard then
		runic_ward_left_out = unweigh_runic_ward(generator, texts)
		unscore_runic_ward(generator, slot)
	end
	-- PoB orders by contribution and cuts what does not fit in the query. Ordered by
	-- id before that, mods that contribute the same do not change places between runs.
	table.sort(generator.modWeights, function(a, b)
		return a.tradeModId < b.tradeModId
	end)
	return runic_ward_left_out
end

-- Drives PoB's generator from the start to the end. With a `unique`, from requested_unique(),
-- no mod is weighed, and the query has its name in place of the group of weights. Returns the
-- query, PoB's message when it has no mods, and whether Runic Ward mods were left out.
local function generate(generator, slot, options, texts, unique)
	local query, message
	generator.requesterCallback = function(_, ...)
		query, message = ...
	end
	generator:StartQuery(slot, options)
	local context = generator.calcContext
	if not context.co then
		error("PoB did not start the query", 0)
	end
	local runic_ward_left_out = false
	if unique then
		-- As PoB does for its special jewels.
		context.special = { queryFilters = {}, queryExtra = { name = unique.name, type = unique.base } }
	else
		runic_ward_left_out = weigh_mods(generator, slot, options, texts)
	end
	context.co = nil
	generator:FinishQuery()
	if unique then
		table.remove(query.stats, 1)
	else
		raise_minimum(generator, query)
	end
	if not options.includeCorrupted then
		exclude_corrupted(query)
	end
	-- A mod required or blocked at any value has an empty table for its limits, which
	-- would be printed as a list.
	for _, stat_group in ipairs(query.stats) do
		for _, filter in ipairs(stat_group.filters) do
			if next(filter.value) == nil then
				filter.value = nil
			end
		end
	end
	-- That of an item searched by name has no filter of its own, and an empty table would be
	-- printed as a list too.
	if next(query.filters) == nil then
		query.filters = nil
	end
	return query, message, runic_ward_left_out
end

-- Whether the query weighs the mods of the listings. The one for a unique item does not.
function trade_query.has_weights(query)
	return query.stats[1].type == "weight"
end

-- The query with what the reader needs to understand it: its mods, with their text
-- and what PoB found each to add to the build, and the stats they were weighed by.
local function describe(generator, query, slot, weights, texts)
	local weighted = trade_query.has_weights(query) and query.stats[1].filters or {}
	local contributions = {}
	for _, weight in ipairs(generator.modWeights) do
		contributions[weight.tradeModId] = weight.meanStatDiff
	end
	local mods = {}
	for index, filter in ipairs(weighted) do
		mods[index] = {
			tradeId = filter.id,
			text = texts[filter.id],
			weight = filter.value.weight,
			contribution = contributions[filter.id],
		}
	end

	local result = { slot = slot, query = query, mods = mods, statWeights = {} }
	for index, weight in ipairs(weights) do
		result.statWeights[index] = { stat = weight.stat, weightMult = weight.weightMult }
		if weight.stat == "FullDPS" then
			-- With no skill counted in Full DPS, PoB weighs the main skill's damage instead.
			result.fullDpsSource = generator.calcContext.baseOutput.FullDPS and "fullDps" or "mainSkill"
		end
	end
	return result
end

-- The query for the request, as the trade site takes it, and its weighted mods.
-- `mod_files` holds PoB's data files named in trade_query.files. The query for a `unique` item has
-- no weighted mod, as trade_query.has_weights() tells.
function trade_query.build(build, request, mod_files)
	local helpers = LoadModule("Classes/TradeHelpers")
	local items_tab = build.itemsTab
	local category, category_err = requested_category(request, items_tab, helpers)
	if not category then
		return nil, category_err
	end
	local unique, unique_err
	if request.unique then
		unique, unique_err = requested_unique(request, items_tab, helpers)
		if not unique then
			return nil, unique_err
		end
		category = unique.category
	end
	if type(request.runes) == "table" then
		local message = runes.check(items_tab, request.runes, request.slot, category)
		if message then
			return invalid(message)
		end
	end
	local weights, weights_err = trade_query.resolve_weights(request.statWeights)
	if not weights then
		return nil, weights_err
	end
	local texts = mod_sources.site_texts(helpers.getTradeStats())
	local mod_message = unknown_mod(request, texts)
	if mod_message then
		return invalid(mod_message)
	end

	local generator = new("TradeQueryGenerator"):TradeQueryGenerator({ itemsTab = items_tab })
	-- The first sale type is the one PoB's trade pane starts with.
	generator.tradeTypeIndex = 1
	local ok, query, message, runic_ward_left_out = pcall(function()
		if not unique then
			complete_table(generator, helpers, category, mod_files)
		end
		return generate(generator, items_tab.slots[request.slot], {
			statWeights = weights,
			maxPrice = request.maxPrice,
			maxPriceType = request.maxPriceType,
			maxLevel = request.maxLevel,
			sockets = request.sockets,
			includeCorrupted = request.includeCorrupted,
			includeRunes = request.includeRunes,
			includeMirrored = request.includeMirrored,
			includeRunicWard = request.includeRunicWard,
			jewelType = request.jewelType,
			special = request.special,
			requiredMods = request.requiredMods,
			blockedMods = request.blockedMods,
		}, texts, unique)
	end)
	if not ok then
		return failure("query_failed", "PoB failed to generate the query: " .. tostring(query))
	elseif unique then
		return describe(generator, query, request.slot, weights, texts)
	elseif #generator.modWeights == 0 then
		return failure("no_weighted_mods", "no mod on '" .. request.slot
			.. "' improves the stats in 'statWeights' in this build"
			.. (runic_ward_left_out and ", besides those of Runic Ward, which 'includeRunicWard' weighs" or ""))
	elseif #query.stats[1].filters == 0 then
		return invalid("'requiredMods' and 'blockedMods' leave no room in the query for weighted mods")
	elseif message then
		return failure("query_failed", "PoB failed to generate the query: " .. message)
	end

	return describe(generator, query, request.slot, weights, texts)
end

return trade_query
